module Main (main) where

import qualified InterruptedSpec
import qualified ReceiptSpec
import Journal (resume)
import System.Environment (getArgs)
import Test.Hspec (hspec)
import Text.Read (readMaybe)

-- Each interruption and each reopen runs in a fresh copy of the test binary.
main :: IO ()
main = do
  args <- getArgs
  case args of
    ["--caller", dir, task, schedule]
      | Just job <- readMaybe task, Just cut <- readMaybe schedule ->
          resume dir job cut >>= print
    ["--caller", dir, task, schedule, api]
      | Just job <- readMaybe task, Just cut <- readMaybe schedule, Just endpoint <- readMaybe api ->
          ReceiptSpec.captureRun dir job cut endpoint >>= print
    _ -> hspec (InterruptedSpec.spec >> ReceiptSpec.spec)
