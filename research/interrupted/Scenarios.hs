module Scenarios (Scenario(..), Kind(..), Invoke, runScenario, validAnswer) where

import Control.Monad (unless)
import qualified Synaphe.AI as AI
import Text.Read (readMaybe)

data Scenario = Agent | Filing Int Int Int deriving (Eq, Read, Show)
data Kind = Model | Lookup deriving (Eq, Read, Show)

-- Position, operation, immutable request, scripted response. Only the driver
-- knows whether the provider supplied terminal evidence for the response.
type Invoke = Int -> Kind -> String -> String -> IO String

-- A plausible answer alone proves neither a completed stream nor a lookup.
validAnswer :: Scenario -> String -> Bool
validAnswer Agent raw = raw == "provisional [S1]"
validAnswer (Filing revision prior current) raw =
  case readMaybe raw :: Maybe (Integer, Integer, [String]) of
    Just draft@(seen, change, citations) ->
      show draft == raw && seen == toInteger revision &&
      change == toInteger current - toInteger prior && citations == ["A", "B"]
    Nothing -> False

runScenario :: Scenario -> Invoke -> IO (Maybe String)
runScenario Agent invoke = do
  result <- AI.runLoop rules (AI.Host model tool) (AI.RunId 1) 3 source
  (outcome, trace) <- either fail pure result
  unless (AI.replay rules trace == Right outcome) (fail "agent replay differs")
  case outcome of
    AI.Proposed answer -> pure (Just answer)
    AI.InvalidProposal _ -> pure Nothing
    _ -> fail (show outcome)
  where
    source = ("S1", "provisional")
    lookupCall = AI.Call "lookup-1" "lookup" (fst source)
    rules = AI.Rules (AI.Definition "lookup-and-cite" 1) resolve validate
    resolve (_, value) call
      | call == lookupCall = Right value
      | otherwise = Left (AI.InvalidArguments "expected lookup S1")
    validate (_, expected) [AI.Exchange call value] answer
      | call == lookupCall && value == expected && validAnswer Agent answer = Right answer
    validate _ _ _ = Left "unsupported citation"

    model context [] = do
      raw <- invoke 1 Model (show ("lookup-and-cite/v1", context)) "lookup S1"
      unless (raw == "lookup S1") (fail "invalid tool request")
      pure (Right (AI.RequestTool lookupCall))
    model context [AI.Exchange call value] = do
      let request = show ("cite/v1", context, call, value)
      raw <- invoke 3 Model request (value ++ " [" ++ AI.arguments call ++ "]")
      pure (Right (AI.Propose raw))
    model _ _ = fail "unexpected exchange"
    tool call expected = do
      raw <- invoke 2 Lookup (show ("lookup/v1", source, call)) expected
      unless (raw == expected) (fail "source mismatch")
      pure (Right raw)

runScenario filing@(Filing revision prior current) invoke = do
  a <- fetch 1 "A" prior
  b <- fetch 2 "B" current
  let request = show ("analyse/v1", filing, [("A", a), ("B", b)])
  raw <- invoke 3 Model request (show (revision, b - a, ["A", "B"]))
  pure (if validAnswer filing raw then Just raw else Nothing)
  where
    fetch position section expected = do
      let request = show ("retrieve/v1", filing, section)
      raw <- invoke position Lookup request (show [expected])
      case readMaybe raw :: Maybe [Integer] of
        Just [value] | show [value] == raw && value == toInteger expected -> pure value
        _ -> fail ("missing, contradictory or changed section " ++ section)
