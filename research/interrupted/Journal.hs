{-# LANGUAGE OverloadedStrings #-}
module Journal
  ( Job(..), Cut(..), Outcome(..), initialize, resume, resumeWith, observeStream, entries, Entry ) where

import Control.Exception (Exception, bracket, catch, throwIO)
import Control.Monad (when)
import Data.IORef (modifyIORef', newIORef, readIORef)
import qualified Database.SQLite.Simple as Q
import Provider (Boundary(..), Mode)
import qualified Provider
import Scenarios (Kind(..), Scenario, runScenario)
import System.Exit (ExitCode(..), exitWith)
import System.FilePath ((</>))

-- Stable for a single run directory, including across provider lookups.
data Job = Job Mode Scenario Int String deriving (Eq, Read, Show)
data Cut = Uninterrupted | Cut Int Boundary deriving (Eq, Read, Show)
data Outcome = Finished String | Rejected | Held | Conflict | Exhausted deriving (Eq, Read, Show)
data Stop = Stop Outcome deriving Show
instance Exception Stop

withClient :: FilePath -> (Q.Connection -> IO a) -> IO a
withClient dir = bracket (Q.open (dir </> "client.db")) Q.close

initialize :: FilePath -> IO ()
initialize dir = do
  Provider.initialize dir
  withClient dir $ \db -> Q.execute_ db
    "CREATE TABLE calls (step INTEGER PRIMARY KEY, request TEXT NOT NULL, answer TEXT)"

type Entry = (Int, String, Maybe String)

entries :: FilePath -> IO [Entry]
entries dir = withClient dir $ \db ->
  Q.query_ db "SELECT step, request, answer FROM calls ORDER BY step"

data Decision = Fresh | Pending | Saved String

-- Reserving a budget slot and retaining the exact intent are one transaction.
-- A pending slot cannot be reclaimed by another invocation of the caller.
reserve :: Q.Connection -> Int -> Int -> String -> IO Decision
reserve db budget step request = Q.withImmediateTransaction db $ do
  rows <- Q.query db "SELECT request, answer FROM calls WHERE step = ?" (Q.Only step)
  case rows of
    [(bound, value)]
      | bound == request -> pure (maybe Pending Saved value)
      | otherwise -> throwIO (Stop Conflict)
    [] -> do
      [Q.Only spent] <- Q.query_ db "SELECT count(*) FROM calls"
      when (spent >= budget) (throwIO (Stop Exhausted))
      Q.execute db "INSERT INTO calls VALUES (?, ?, NULL)" (step, request)
      pure Fresh
    _ -> fail "multiple entries for one position"

resume :: FilePath -> Job -> Cut -> IO Outcome
resume dir job@(Job mode _ _ _) = resumeWith (Provider.lookupFinal dir mode) dir job

-- A provider-specific lookup may supply evidence for a pending model call.
resumeWith :: (Int -> String -> IO (Maybe String)) -> FilePath -> Job -> Cut -> IO Outcome
resumeWith = observeStream (\_ _ -> pure ())

-- The optional hook represents the first model event on the original connection.
observeStream :: (Int -> String -> IO ()) -> (Int -> String -> IO (Maybe String))
              -> FilePath -> Job -> Cut -> IO Outcome
observeStream opened findAnswer dir job@(Job mode scenario budget _) schedule = withClient dir $ \db -> do
  let invoke step kind input scripted = do
        let request = show (job, step, kind, input)
            cut point = when (schedule == Cut step point) (exitWith (ExitFailure 42))
            save body = do
              Q.execute db "UPDATE calls SET answer = ? WHERE step = ? AND request = ? AND answer IS NULL"
                (body, step, request)
              [Q.Only actual] <- Q.query db "SELECT answer FROM calls WHERE step = ?" (Q.Only step)
              when (actual /= body) (fail "conflicting observation")
              cut ObservationSaved
              pure body
        cut BeforeIntent
        decision <- reserve db budget step request
        case decision of
          Saved body -> pure body
          Pending | kind == Lookup -> throwIO (Stop Held)
          Pending -> do
            found <- findAnswer step request
            maybe (throwIO (Stop Held)) save found
          Fresh -> do
            cut AfterIntent
            -- Chunks are volatile. Only a terminal return or matching
            -- receipt can promote the assembled body to an observation.
            buffer <- newIORef ""
            let emit part = do
                  previous <- readIORef buffer
                  when (kind == Model && null previous) (opened step request)
                  modifyIORef' buffer (++ part)
            Provider.send dir mode step kind request scripted emit cut
            cut AnswerReturned
            readIORef buffer >>= save
  catch (maybe Rejected Finished <$> runScenario scenario invoke) (\(Stop outcome) -> pure outcome)
