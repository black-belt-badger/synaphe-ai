{-# LANGUAGE OverloadedStrings #-}
module Fixtures (fixtureRuns) where

import Control.Monad (unless)
import qualified Data.Text as T
import qualified Ollama.Native.Client as Client
import qualified Ollama.Native.Contracts as O
import ReviewCase (Proposal(..))
import Synaphe.AI

type Send = O.ChatInput -> IO (Either Client.ClientError O.ChatFinal)

fixtureRuns :: (String -> Send -> IO (Outcome Proposal,(Int,Int))) -> IO ()
fixtureRuns run = do
  args <- either fail pure (O.validateObject "{\"source\":\"S1\"}")
  let good = O.ToolCall (Just "req-7") Nothing "lookup" args
      metrics = O.Metrics Nothing Nothing (Just "stop") Nothing Nothing Nothing Nothing Nothing Nothing Nothing
      result text calls = O.ChatFinal (O.ChatPart O.Assistant text Nothing calls Nothing []) metrics
      final citation = result ("{\"revision\":4,\"citation\":\"" <> citation <> "\",\"statement\":\"provisional\"}") []
      send reply _ = pure (Right reply)
      exchange second input = case O.chatInputFields input of
        (_,[_],_) -> pure (Right (result "" [good]))
        (_,[_,assistant,tool],_) -> do
          unless (O.messageRole assistant == O.Assistant && O.messageRole tool == O.Tool &&
                  map O.toolCallId (O.messageToolCalls assistant) == [Just "req-7"] &&
                  O.messageToolResult tool == Just (O.ToolResultRef (Just "lookup") (Just "req-7")) &&
                  O.messageContent tool == "provisional") (fail "uncorrelated tool exchange")
          pure (Right second)
        _ -> fail "unexpected transcript"
      check label sender predicate expectedCounts = do
        (actual,counts) <- run "fixture" sender
        unless (predicate actual && counts == expectedCounts) (fail (label ++ show (actual,counts)))
      failure prefix (ProviderFailure reason) = prefix `T.isInfixOf` T.pack reason
      failure _ _ = False
      rejected reason (ToolRejected _ actual) = reason == actual
      rejected _ _ = False
      timeout = Client.ClientError (Client.TimedOut Client.HeadersDeadline) Client.OpenThroughHeaders Client.Unknown Nothing
      unavailable = Client.ClientError Client.TransportFailed Client.OpenThroughHeaders Client.Unsent Nothing
  check "lookup" (exchange (final "S1")) (== Proposed (Proposal 4 "S1" "provisional")) (2,1)
  check "malformed" (send (result "no JSON" [])) (failure "InvalidContent") (1,0)
  check "disallowed" (send (result "" [good {O.toolCallName = "write"}])) (rejected UnknownTool) (1,0)
  check "incomplete" (send ((final "S1") {O.chatMetrics = metrics {O.doneReason = Just "length"}}))
    (failure "Incomplete") (1,0)
  check "timeout" (const (pure (Left timeout))) (failure "HeadersDeadline") (1,0)
  check "unavailable" (const (pure (Left unavailable))) (failure "TransportFailed") (1,0)
  check "repeat" (exchange (result "" [good])) (rejected RepeatedCallId) (2,1)
  check "ungrounded" (exchange (final "S2")) (== InvalidProposal "unsupported citation") (2,1)
  putStrLn "Eight offline Ollama cases passed."
