module Main (main) where

import Control.Monad (unless)
import Data.IORef
import Synaphe.AI

data Document = Document Int [(String,String)] deriving Eq
data Tool = Lookup String deriving Eq
data Draft = Draft (Maybe Int) String String deriving Eq
data Proposal = Proposal Int String String deriving (Eq,Show)

rules :: Rules Document Tool Draft Proposal
rules = Rules (Definition "bulletin-review" 1) resolve validate
  where
    resolve (Document _ sources) call
      | toolName call /= "lookup" = Left UnknownTool
      | Just source <- lookup (arguments call) sources = Right (Lookup source)
      | otherwise = Left (InvalidArguments "unknown source")
    validate (Document revision sources) _ (Draft rev citation statement)
      | rev /= Just revision = Left "missing or stale revision"
      | null statement = Left "empty correction"
      | lookup citation sources /= Just statement = Left "unsupported citation"
      | otherwise = Right (Proposal revision citation statement)

main :: IO ()
main = do
  let document = Document 4 [("S1","provisional")]
      call = Call "lookup-1" "lookup" "S1"
      draft = Draft (Just 4) "S1" "provisional"
      expected = Proposed (Proposal 4 "S1" "provisional")
      direct answer _ _ = pure answer
      model _ [] = pure (Right (RequestTool call))
      model _ [Exchange original "provisional"] | original == call = pure (Right (Propose draft))
      model _ _ = fail "tool result lost its call ID or content"
      run label budget respond outcome counts = do
        calls <- newIORef (0,0 :: Int)
        let host = Host
              (\ctx exchanges -> modifyIORef' calls (\(m,t) -> (m+1,t)) >> respond ctx exchanges)
              (\_ (Lookup value) -> modifyIORef' calls (\(m,t) -> (m,t+1)) >> pure (Right value))
        result <- runLoop rules host (RunId 7) budget document
        (actual, trace) <- either fail pure result
        unless (actual == outcome && replay rules trace == Right outcome) (fail label)
        actualCounts <- readIORef calls
        unless (actualCounts == (counts :: (Int,Int))) (fail (label ++ show actualCounts))
      propose = direct . Right . Propose
      bad = Call "x" "write" "S1"
      invalid = Call "x" "lookup" "?"
      endless _ history = pure (Right (RequestTool (Call (show (length history)) "lookup" "S1")))
  run "cited lookup" 3 model expected (2,1)
  run "direct" 1 (propose draft) expected (1,0)
  run "no budget" 0 model BudgetExhausted (0,0)
  run "no tool budget" 1 model BudgetExhausted (1,0)
  run "unbounded model" 8 endless BudgetExhausted (4,4)
  run "unknown tool" 3 (direct (Right (RequestTool bad))) (ToolRejected bad UnknownTool) (1,0)
  run "invalid args" 3 (direct (Right (RequestTool invalid)))
    (ToolRejected invalid (InvalidArguments "unknown source")) (1,0)
  run "repeat" 8 (direct (Right (RequestTool call))) (ToolRejected call RepeatedCallId) (2,1)
  run "refused" 2 (direct (Right (Refuse "private"))) (Refused "private") (1,0)
  run "unknown" 2 (direct (Right (NeedEvidence "timestamp"))) (InsufficientEvidence "timestamp") (1,0)
  run "failed" 2 (direct (Left "offline")) (ProviderFailure "offline") (1,0)
  run "missing revision" 1 (propose (Draft Nothing "S1" "provisional"))
    (InvalidProposal "missing or stale revision") (1,0)
  run "stale" 1 (propose (Draft (Just 3) "S1" "provisional"))
    (InvalidProposal "missing or stale revision") (1,0)
  run "uncited" 1 (propose (Draft (Just 4) "unknown" "provisional"))
    (InvalidProposal "unsupported citation") (1,0)
  run "malformed" 1 (propose (Draft (Just 4) "S1" "")) (InvalidProposal "empty correction") (1,0)
  print expected
