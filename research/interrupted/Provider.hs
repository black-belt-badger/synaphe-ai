{-# LANGUAGE OverloadedStrings #-}
-- A scripted provider and a test-only observer. Only lookupFinal is available
-- to a recovering caller. The attempt log is never a source of answers.
module Provider
  ( Mode(..), Boundary(..), initialize, send, lookupFinal
  , attempts, injectReceipt, Attempt
  ) where

import Control.Exception (bracket)
import Control.Monad (when)
import qualified Database.SQLite.Simple as Q
import Scenarios (Kind(..))
import System.FilePath ((</>))

data Mode = Opaque | Receipted deriving (Eq, Read, Show)
data Boundary = BeforeIntent | AfterIntent | InStream | BodyReady
              | ProviderDone | AnswerReturned | ObservationSaved
  deriving (Eq, Read, Show, Enum, Bounded)

withProvider :: FilePath -> (Q.Connection -> IO a) -> IO a
withProvider dir = bracket (Q.open (dir </> "provider.db")) Q.close

initialize :: FilePath -> IO ()
initialize dir = withProvider dir $ \db -> do
  Q.execute_ db "CREATE TABLE attempts (step INTEGER, kind TEXT, request TEXT, body TEXT, done INTEGER)"
  Q.execute_ db "CREATE TABLE receipts (step INTEGER PRIMARY KEY, request TEXT, status TEXT, body TEXT)"

-- One test directory represents one run. A position addresses a receipt,
-- but the provider must return the original request and terminal status too.
lookupFinal :: FilePath -> Mode -> Int -> String -> IO (Maybe String)
lookupFinal _ Opaque _ _ = pure Nothing
lookupFinal dir Receipted step request = withProvider dir $ \db -> do
  rows <- Q.query db "SELECT request, status, body FROM receipts WHERE step = ?" (Q.Only step)
  pure $ case rows of
    [(bound, status, body)] | bound == request && status == ("complete" :: String) -> Just body
    _ -> Nothing

send :: FilePath -> Mode -> Int -> Kind -> String -> String
     -> (String -> IO ()) -> (Boundary -> IO ()) -> IO ()
send dir mode step kind request scripted emit cut = withProvider dir $ \db -> do
  Q.execute db "INSERT INTO attempts VALUES (?, ?, ?, '', 0)" (step, show kind, request)
  -- Record each actual invocation separately, even a duplicate. The first
  -- chunk and the complete-looking body both precede the terminal event.
  let progress :: String -> Int -> IO ()
      progress body done = Q.execute db
        "UPDATE attempts SET body = ?, done = ? WHERE rowid = last_insert_rowid()" (body, done)
      (first, rest) = splitAt (div (length scripted) 2) scripted
      answer = first ++ rest
  case kind of
    Model -> do
      progress first 0
      emit first
      cut InStream
      progress answer 0
      emit rest
      cut BodyReady
    Lookup -> emit answer
  Q.withTransaction db $ do
    progress answer 1
    when (kind == Model && mode == Receipted) $
      Q.execute db "INSERT INTO receipts VALUES (?, ?, 'complete', ?)" (step, request, answer)
  cut ProviderDone

-- Observer and late-delivery controls used by the parent test process only.
type Attempt = (Int, String, String, String, Int)

attempts :: FilePath -> IO [Attempt]
attempts dir = withProvider dir $ \db ->
  Q.query_ db "SELECT step, kind, request, body, done FROM attempts ORDER BY rowid"

injectReceipt :: FilePath -> Int -> String -> String -> String -> IO ()
injectReceipt dir step request status body = withProvider dir $ \db ->
  Q.execute db "INSERT INTO receipts VALUES (?, ?, ?, ?)" (step, request, status, body)
