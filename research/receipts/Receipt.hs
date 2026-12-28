{-# LANGUAGE OverloadedStrings #-}
-- A narrow test policy for the two synthetic callers. Endpoint and project
-- come from the trusted transport, never from model output.
module Receipt
  ( Endpoint(..), Ticket(..), Turn(..), Fetch(..), Result(..), captureId, recover ) where

import Control.Monad (guard)
import Data.Aeson (Object, Value(..), object, withObject, (.:), (.:?), (.=), decodeStrict')
import Data.Aeson.Key (Key)
import Data.Aeson.Types (Parser, parseMaybe)
import Data.Text.Encoding (encodeUtf8)

data Endpoint = Ollama | OllamaResponses | OllamaChat | Responses | Chat deriving (Eq, Read, Show)
data Turn = AskSource | Draft deriving (Eq, Read, Show)
data Ticket = Ticket
  { endpoint :: Endpoint, project :: String, model :: String
  , request :: String, attempt :: String, resultId :: Maybe String, turn :: Turn
  } deriving (Eq, Read, Show)
data Fetch = Fetch Endpoint String Int Value
data Result = LookupS1 String | Answer String deriving (Eq, Read, Show)

-- Capture a locator on the original connection before losing the stream.
-- This does not certify completion or guarantee storage.
captureId :: Endpoint -> Value -> Maybe String
captureId api = parseMaybe $ withObject "early event" $ \event -> do
  source <- case api of
    Responses -> do
      field event "type" "response.created"
      response <- event .: "response"
      field response "object" "response"
      pure response
    Chat -> field event "object" "chat.completion.chunk" >> pure event
    _ -> fail "no supported result lookup"
  nonempty =<< source .: "id"

-- Require one successful GET matching an independently saved association.
-- Metadata search alone cannot supply the missing association.
recover :: Ticket -> String -> [Fetch] -> Maybe Result
recover ticket pending [Fetch api scope 200 body] = do
  guard (api == endpoint ticket && scope == project ticket && pending == request ticket)
  ident <- resultId ticket
  guard (all (not . null) [scope, pending, ident, model ticket, attempt ticket])
  parseMaybe (withObject "stored answer" $ \o -> do
    field o "id" ident
    field o "model" (model ticket)
    meta <- o .: "metadata"
    field meta "attempt" (attempt ticket)
    case api of
      Responses -> responseItem (turn ticket) o
      Chat -> chatChoice (turn ticket) o
      _ -> fail "no supported result lookup") body
recover _ _ _ = Nothing

field :: Object -> Key -> String -> Parser ()
field o key wanted = do
  actual <- o .: key
  guard (actual == wanted)

noValue :: Object -> Key -> Parser ()
noValue o key = do
  value <- o .:? key
  guard (value == (Nothing :: Maybe Value))

nonempty :: String -> Parser String
nonempty s = guard (not (null s)) >> pure s

responseItem :: Turn -> Object -> Parser Result
responseItem expected o = do
  field o "object" "response"
  field o "status" "completed"
  noValue o "error"
  noValue o "incomplete_details"
  [item] <- o .: "output"
  field item "status" "completed"
  case expected of
    AskSource -> do
      field item "type" "function_call"
      ident <- item .: "call_id"
      lookupCall ident item
    Draft -> do
      field item "type" "message"
      field item "role" "assistant"
      phase <- item .:? "phase"
      guard (maybe True (== ("final_answer" :: String)) phase)
      [part] <- item .: "content"
      field part "type" "output_text"
      Answer <$> (nonempty =<< part .: "text")

chatChoice :: Turn -> Object -> Parser Result
chatChoice expected o = do
  field o "object" "chat.completion"
  [choice] <- o .: "choices"
  message <- choice .: "message"
  field message "role" "assistant"
  noValue message "refusal"
  noValue message "function_call"
  case expected of
    Draft -> do
      field choice "finish_reason" "stop"
      tools <- message .:? "tool_calls"
      guard (maybe True (null :: [Value] -> Bool) tools)
      Answer <$> (nonempty =<< message .: "content")
    AskSource -> do
      field choice "finish_reason" "tool_calls"
      content <- message .:? "content"
      guard (maybe True (null :: String -> Bool) content)
      [call] <- message .: "tool_calls"
      field call "type" "function"
      ident <- call .: "id"
      lookupCall ident =<< call .: "function"

lookupCall :: String -> Object -> Parser Result
lookupCall ident fn = do
  field fn "name" "lookup"
  raw <- fn .: "arguments"
  let expected = object ["source" .= String "S1"]
  guard (decodeStrict' (encodeUtf8 raw) == Just expected)
  LookupS1 <$> nonempty ident
