module Main (main) where

import Control.Monad (unless)
import Scenarios (Kind(..), Scenario(..), runScenario)
import System.Environment (getArgs)
import System.FilePath ((</>))

main :: IO ()
main = do
  [directory] <- getArgs
  let invoke _ Lookup _ local = pure local
      invoke 1 Model _ _ = readFile (directory </> "lookup")
      invoke 3 Model _ _ = readFile (directory </> "agent")
      invoke _ Model _ _ = fail "unexpected agent turn"
      filing _ Lookup _ local = pure local
      filing 3 Model _ _ = readFile (directory </> "filing")
      filing _ Model _ _ = fail "unexpected filing turn"
  agent <- runScenario Agent invoke
  report <- runScenario (Filing 1 100 120) filing
  unless (agent == Just "provisional [S1]" && report == Just "(1,20,[\"A\",\"B\"])")
    (fail "recovered results did not satisfy the scenarios")
  putStrLn "Recovered results passed bounded agent replay and offline filing validation."
