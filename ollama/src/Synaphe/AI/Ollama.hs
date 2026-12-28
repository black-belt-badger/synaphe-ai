{-# LANGUAGE OverloadedStrings #-}
-- | Convert one complete native chat turn into a bounded-loop reply.
module Synaphe.AI.Ollama
  ( AdapterError(..), chatTurn, localChat ) where

import Data.Aeson.Encoding (encodingToLazyByteString)
import qualified Data.ByteString.Lazy as LBS
import qualified Data.Text as T
import Data.Text.Encoding (decodeUtf8, encodeUtf8)
import Ollama.JSON (objectEncoding)
import qualified Ollama.Native.Client as Client
import qualified Ollama.Native.Contracts as O
import Ollama.Native.Operations (prepareChat)
import qualified Synaphe.AI as AI

data AdapterError = ClientFailure Client.ClientError | InvalidHistory String
                  | UnexpectedRole O.Role | Incomplete T.Text | MultipleCalls
                  | InvalidContent String
  deriving (Eq, Show)

localChat :: Client.Client -> O.ChatInput -> IO (Either Client.ClientError O.ChatFinal)
localChat client = Client.runSingle client . prepareChat O.ConfiguredServer

-- | Supply the model, initial messages and inference options per turn. The
-- caller decodes the final content. Raw JSON arguments are passed to its
-- registry for validation before any tool interpreter can run.
chatTurn :: Monad m
         => (O.ChatInput -> m (Either Client.ClientError O.ChatFinal))
         -> O.Model -> [O.Message] -> O.ChatOptions
         -> (T.Text -> Either String (AI.Reply draft)) -> [AI.Exchange]
         -> m (Either AdapterError (AI.Reply draft))
chatTurn send model prompt options decode exchanges =
  case traverse messages exchanges of
    Left err -> pure (Left (InvalidHistory err))
    Right history -> do
      answer <- send (O.chatInput model (prompt ++ concat history) options)
      pure $ case answer of
        Left err -> Left (ClientFailure err)
        Right final -> interpret final
  where
    interpret final
      | O.chatRole part /= O.Assistant = Left (UnexpectedRole (O.chatRole part))
      | Just reason <- O.doneReason (O.chatMetrics final), reason /= "stop" = Left (Incomplete reason)
      | otherwise = case O.chatToolCalls part of
          [] -> either (Left . InvalidContent) Right (decode (O.chatContent part))
          [call] -> Right (AI.RequestTool (toCall call))
          _ -> Left MultipleCalls
      where part = O.finalMessage final
    toCall call = AI.Call ident (T.unpack (O.toolCallName call)) raw
      where
        ident = case O.toolCallId call of
          Just native | T.null native -> ""
          Just native -> "native/" ++ T.unpack native
          Nothing -> "turn/" ++ show (length exchanges + 1)
        raw = T.unpack (decodeUtf8 (LBS.toStrict (encodingToLazyByteString
                (objectEncoding (O.toolCallArguments call)))))
    messages (AI.Exchange call value) = do
      args <- O.validateObject (encodeUtf8 (T.pack (AI.arguments call)))
      let name = T.pack (AI.toolName call)
          nativeId = T.stripPrefix "native/" (T.pack (AI.callId call))
          invoked = O.ToolCall nativeId Nothing name args
          assistant = O.Message O.Assistant "" Nothing [] [invoked] Nothing
          result = O.Message O.Tool (T.pack value) Nothing [] []
                     (Just (O.ToolResultRef (Just name) nativeId))
      pure [assistant,result]
