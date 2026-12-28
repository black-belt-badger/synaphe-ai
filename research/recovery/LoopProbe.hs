-- Cross-check one research schedule with the production bounded loop.
-- Each invocation owns a fixture directory exclusively.
module Main (main) where

import Control.Monad (unless, when)
import qualified Synaphe.AI as AI
import System.Directory (doesFileExist, renameFile)
import System.Environment (getArgs)
import System.Exit (ExitCode(..), exitWith)
import System.FilePath ((</>))
import Text.Read (readMaybe)

data Wire = Lookup | Value String | Answer String deriving (Eq, Read, Show)
data Mode = Disposable | AppSteps | Resumable deriving (Eq, Read, Show)

-- A committed intent with no response makes the next attempt stop.
-- Rename models process interruption only. This probe assumes one writer.
checkpoint :: FilePath -> Mode -> String -> String -> IO Wire -> IO Wire
checkpoint dir mode schedule key action = do
  let path = dir </> key
      record value = writeFile (path ++ ".tmp") value >> renameFile (path ++ ".tmp") path
      stop location = when (schedule == location ++ key) (exitWith (ExitFailure 42))
  exists <- doesFileExist path
  if mode /= Disposable && exists then do
    saved <- readFile path
    maybe (exitWith (ExitFailure 43)) pure (readMaybe saved)
  else do
    when (mode /= Disposable) (record "in flight")
    value <- action
    stop "answered-"
    when (mode /= Disposable) (record (show value))
    stop "observed-"
    pure value

run :: FilePath -> Mode -> String -> IO ()
run dir mode schedule = do
  let invoke key response = checkpoint dir mode schedule key $ do
        appendFile (dir </> "callbacks") (key ++ "\n")
        pure response
      call = AI.Call "one" "lookup" "S1"
      validate :: () -> [AI.Exchange] -> String -> Either String String
      validate () [AI.Exchange seen value] claim
        | seen == call && value == "provisional" && claim == value = Right claim
      validate _ _ _ = Left "unsupported claim"
      resolve () wanted
        | wanted == call = Right ()
        | otherwise = Left AI.UnknownTool
      rules = AI.Rules (AI.Definition "r2-probe" 1) resolve validate
      ask () [] = do
        value <- invoke "ask" Lookup
        pure $ if value == Lookup then Right (AI.RequestTool call) else Left "invalid call"
      ask () [AI.Exchange seen value] | seen == call = do
        wire <- invoke "finish" (Answer value)
        pure $ case wire of
          Answer claim -> Right (AI.Propose claim)
          _ -> Left "invalid proposal"
      ask _ _ = pure (Left "invalid history")
      lookupTool _ () = do
        wire <- invoke "lookup" (Value "provisional")
        pure $ case wire of
          Value v -> Right v
          _ -> Left "invalid observation"
  result <- case mode of
    AppSteps -> do
      Right (AI.RequestTool wanted) <- ask () []
      Right tool <- pure (resolve () wanted)
      Right observation <- lookupTool wanted tool
      let history = [AI.Exchange wanted observation]
      Right (AI.Propose draft) <- ask () history
      pure (validate () history draft)
    _ -> do
      Right (outcome, trace) <- AI.runLoop rules (AI.Host ask lookupTool) (AI.RunId 1) 3 ()
      unless (AI.replay rules trace == Right outcome) (fail "trace disagrees")
      pure $ case outcome of
        AI.Proposed value -> Right value
        _ -> Left (show outcome)
  unless (result == Right "provisional") (fail (show result))

main :: IO ()
main = do
  args <- getArgs
  case args of
    [dir, name, schedule] | Just mode <- readMaybe name -> run dir mode schedule
    _ -> fail "expected DIRECTORY MODE CUT"
