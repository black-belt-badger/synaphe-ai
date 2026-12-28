{-# LANGUAGE OverloadedStrings #-}
module Main (main) where

import Control.Monad (unless)
import Fixtures (fixtureRuns)
import Data.Aeson (eitherDecodeStrict', withObject, (.:))
import Data.Aeson.Types (parseEither)
import Data.IORef
import qualified Data.Text as T
import Data.Text.Encoding (encodeUtf8)
import qualified Ollama.Native.Client as Client
import qualified Ollama.Native.Contracts as O
import ReviewCase
import Synaphe.AI
import Synaphe.AI.Ollama
import System.Environment (getArgs)
import System.Exit (die)

main :: IO ()
main = do
  args <- getArgs
  case args of
    ["--fixtures"] -> fixtureRuns run
    [tag] -> Client.withClient Client.localConfig $ \client -> do
      (outcome, counts) <- run tag (localChat client)
      print (outcome, counts)
      unless (outcome == Proposed (Proposal 4 "S1" "provisional") && counts == (2,1))
        (die "live check did not qualify")
    _ -> die "usage: ollama-review MODEL | --fixtures"

run :: String -> (O.ChatInput -> IO (Either Client.ClientError O.ChatFinal))
    -> IO (Outcome Proposal, (Int,Int))
run tag send = do
  model <- maybe (die "invalid model name") pure (O.mkModel (T.pack tag))
  name <- maybe (die "invalid tool name") pure (O.nonEmptyText "lookup")
  params <- either die pure (O.validateObject "{\"type\":\"object\",\"properties\":{\"source\":{\"type\":\"string\"}},\"required\":[\"source\"]}")
  settings <- either die pure (O.validateObject "{\"temperature\":0,\"num_ctx\":4096,\"num_predict\":256}")
  let lookupTool = O.ToolDefinition name (Just "Read the status recorded by a source ID.") params
      options first = O.ChatOptions
        O.defaultInferenceOptions { O.inferenceThinking = Just (O.ThinkEnabled False)
                                  , O.inferenceModelOptions = Just settings
                                  , O.inferenceFormat = if first then Nothing else Just O.JSONFormat }
        [lookupTool | first]
      prompt = [O.userMessage "Check bulletin revision 4 against source S1. First call lookup with source S1. Then return only a JSON object with revision (integer), citation (source ID), and statement (the exact status word returned by lookup)."]
      decode text = do
        value <- eitherDecodeStrict' (encodeUtf8 text)
        Propose <$> parseEither (withObject "draft" $ \o ->
          Draft <$> o .: "revision" <*> o .: "citation" <*> o .: "statement") value
      wireRules = rules { resolveTool = \ctx call -> do
        value <- either (Left . InvalidArguments) Right (eitherDecodeStrict' (encodeUtf8 (T.pack (arguments call))))
        source <- either (Left . InvalidArguments) Right (parseEither (withObject "arguments" (.: "source")) value)
        resolveTool rules ctx call { arguments = source } }
      document = Document 4 [("S1","provisional")]
  counts <- newIORef (0 :: Int, 0 :: Int)
  let ask _ exchanges = do
        modifyIORef' counts (\(m,t) -> (m+1,t))
        either (Left . show) Right <$> chatTurn send model prompt
          (options (null exchanges)) decode exchanges
      lookupSource _ (Lookup value) = do
        modifyIORef' counts (\(m,t) -> (m,t+1))
        pure (Right value)
  result <- runLoop wireRules (Host ask lookupSource) (RunId 7) 3 document
  (outcome, trace) <- either die pure result
  actual <- readIORef counts
  unless (replay wireRules trace == Right outcome) (die "engine replay diverged")
  pure (outcome, actual)
