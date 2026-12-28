{-# LANGUAGE OverloadedStrings #-}
module ReceiptSpec (spec, captureRun) where

import Control.Monad (forM_, replicateM_, when)
import Data.Aeson (Value(..), object, toJSON, Key, (.=))
import qualified Data.Aeson.KeyMap as KM
import qualified InterruptedSpec as Trial
import Journal (Job(..), Outcome(..), Cut(..), entries, initialize, observeStream, resumeWith)
import Provider (Boundary(..), Mode(..))
import Receipt
import Scenarios (Scenario(..))
import System.FilePath ((</>))
import Text.Read (readMaybe)
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec (Spec, around, describe, it, shouldBe, shouldReturn)

-- Synthetic wire objects. The early locator and later GET are separate inputs.
early :: Endpoint -> Value
early Responses = object ["type" .= String "response.created", "sequence_number" .= (0 :: Int),
  "response" .= object ["object" .= String "response", "id" .= String "resp_7",
                        "status" .= String "in_progress"]]
early _ = object ["object" .= String "chat.completion.chunk", "id" .= String "chatcmpl_7"]

ticketFor :: Endpoint -> Turn -> String -> Ticket
ticketFor api purpose intent =
  Ticket api "project-a" "fixture-model" intent "attempt-7" (captureId api (early api)) purpose

-- Write the fixture association in the original child, before BodyReady.
-- No subsequent GET or observer log can reconstruct a missing ticket.
captureRun :: FilePath -> Job -> Cut -> Endpoint -> IO Outcome
captureRun dir task cut api = observeStream opened noLookup dir task cut
  where
    opened step intent = when (cut == Cut step BodyReady) $ do
      let purpose = if step == 1 then AskSource else Draft
      writeFile (dir </> "ticket") (show (ticketFor api purpose intent))
    noLookup _ _ = fail "unexpected recovery during initial dispatch"

interrupted :: FilePath -> Job -> Int -> Endpoint -> IO Ticket
interrupted dir task n api = do
  initialize dir
  Trial.runWith [show api] dir task (Cut n BodyReady) Nothing
  Just ticket <- readMaybe <$> readFile (dir </> "ticket")
  pure ticket

stored :: Endpoint -> String -> [Value] -> Value
stored api status items = object $
  ["model" .= String "fixture-model", "metadata" .= object ["attempt" .= String "attempt-7"]] ++
  case api of
    Responses -> ["object" .= String "response", "id" .= String "resp_7",
      "status" .= status, "output" .= items, "error" .= Null, "incomplete_details" .= Null]
    _ -> ["object" .= String "chat.completion", "id" .= String "chatcmpl_7",
      "choices" .= [object ["finish_reason" .= status, "index" .= (0 :: Int), "message" .= m] | m <- items]]

message :: Endpoint -> String -> Value
message Responses txt = object ["type" .= String "message", "role" .= String "assistant",
  "status" .= String "completed", "content" .= [object ["type" .= String "output_text", "text" .= txt]]]
message _ txt = object ["role" .= String "assistant", "content" .= txt, "refusal" .= Null]

draft :: Endpoint -> String -> Value
draft api txt = stored api (if api == Responses then "completed" else "stop") [message api txt]

tool :: Endpoint -> String -> Value
tool api args =
  let fn = ["name" .= String "lookup", "arguments" .= args]
  in case api of
    Responses -> stored api "completed" [object (fn ++ ["type" .= String "function_call",
      "call_id" .= String "lookup-1", "status" .= String "completed"])]
    _ -> stored api "tool_calls" [object ["role" .= String "assistant", "content" .= Null,
      "tool_calls" .= [object ["type" .= String "function", "id" .= String "lookup-1",
                                "function" .= object fn]]]]

change :: Key -> Value -> Value -> Value
change key value (Object fields) = Object (KM.insert key value fields)
change _ _ other = other

fetch :: Endpoint -> Value -> Fetch
fetch api = Fetch api "project-a" 200

-- Only a verified tool call with the original fixture correlation ID can
-- continue to the real bounded loop. A draft still faces caller validation.
resolve :: Ticket -> [Fetch] -> Int -> String -> IO (Maybe String)
resolve ticket candidates step pending = pure $ case (step, recover ticket pending candidates) of
  (1, Just (LookupS1 "lookup-1")) -> Just "lookup S1"
  (3, Just (Answer text)) -> Just text
  _ -> Nothing

spec :: Spec
spec = describe "provider receipt policy" $ do
  forM_ [Responses, Chat] $ \api -> describe (show api) $ do
    let ticket = ticketFor api Draft "original"
        text = "provisional [S1]"
        body = draft api text
        get = fetch api body
        readOne value = recover ticket "original" [fetch api value]
    it "captures a locator but holds a lost ID, missing, duplicate or unbound answer" $ do
      readOne body `shouldBe` Just (Answer text)
      readOne (early api) `shouldBe` Nothing
      forM_ [[], [get, get], [Fetch api "other" 200 body], [Fetch api "project-a" 404 body],
             [Fetch OllamaResponses "project-a" 200 body]] $ \results ->
        recover ticket "original" results `shouldBe` Nothing
      recover ticket {resultId = Nothing} "original" [get] `shouldBe` Nothing
      recover ticket "changed" [get] `shouldBe` Nothing
      forM_ [change "id" (String "other") body, change "model" (String "other") body,
             change "metadata" (object ["attempt" .= String "other"]) body] $ \wrong ->
        readOne wrong `shouldBe` Nothing

    it "requires a single final answer and rejects refusals and partial content" $ do
      let item = message api text
          (success, invalid, refused) = case api of
            Responses -> ("completed", ["queued","in_progress","incomplete","cancelled","failed","unknown"],
              change "content" (toJSON [object ["type" .= String "refusal"]]) item)
            _ -> ("stop", ["length","content_filter","tool_calls","unknown"],
              change "refusal" (String "declined") item)
      forM_ invalid $ \status -> readOne (stored api status [item]) `shouldBe` Nothing
      forM_ [[], [item, item], [refused], [message api ""], [change "role" (String "user") item]] $ \items ->
        readOne (stored api success items) `shouldBe` Nothing

      case api of
        Responses -> do
          readOne (stored api success [change "status" (String "incomplete") item]) `shouldBe` Nothing
          readOne (change "incomplete_details" (object []) body) `shouldBe` Nothing
        _ -> readOne (change "object" (String "chat.completion.chunk") body) `shouldBe` Nothing

    it "validates the complete source lookup before invoking a tool" $ do
      let invoke args = recover (ticketFor api AskSource "original") "original" [fetch api (tool api args)]
      invoke "{\"source\":\"S1\"}" `shouldBe` Just (LookupS1 "lookup-1")
      forM_ ["{", "{}", "{\"source\":\"S2\"}", "{\"source\":\"S1\",\"extra\":1}"] $ \args ->
        invoke args `shouldBe` Nothing

    around (withSystemTempDirectory "receipt") $ do
      forM_ [(Agent, 1, AskSource, text), (Agent, 3, Draft, text),
             (Filing 1 100 120, 3, Draft, "(1,20,[\"A\",\"B\"])")] $ \(scenario, n, purpose, answer) ->
        it ("recovers " ++ show scenario ++ " step " ++ show n ++ " without resending") $ \dir -> do
          let task = Job Receipted scenario 3 "fixture/v1"
          saved <- interrupted dir task n api
          before <- entries dir
          let response = case purpose of
                AskSource -> tool api "{\"source\":\"S1\"}"
                Draft -> draft api answer
              restart association replies =
                resumeWith (resolve association replies) dir task Uninterrupted
              candidate = fetch api response
          restart saved {resultId = Nothing} [candidate] `shouldReturn` Held
          restart saved [candidate, candidate] `shouldReturn` Held
          restart saved [Fetch api "project-a" 404 Null] `shouldReturn` Held
          entries dir `shouldReturn` before
          Trial.check dir task n (n-1) (3-n)
          restart saved [candidate] `shouldReturn` Finished answer
          restart saved [] `shouldReturn` Finished answer
          Trial.check dir task 3 3 0

      it "never executes plain text that resembles the agent's tool request" $ \dir -> do
        let task = Job Receipted Agent 3 "fixture/v1"
        saved <- interrupted dir task 1 api
        let wrongTurn = saved {turn = Draft}
            textOnly = fetch api (draft api "lookup S1")
        resumeWith (resolve wrongTurn [textOnly]) dir task Uninterrupted `shouldReturn` Held
        Trial.check dir task 1 0 2

      it "protects a changed filing and rejects a completed but unsupported draft" $ \dir -> do
        let task = Job Receipted (Filing 1 100 120) 3 "fixture/v1"
            changed = Job Receipted (Filing 2 100 130) 3 "fixture/v1"
        saved <- interrupted dir task 3 api
        let receipt = fetch api (draft api "(1,30,[\"A\",\"B\"])")
            findAnswer = resolve saved [receipt]
        resumeWith findAnswer dir changed Uninterrupted `shouldReturn` Conflict
        Trial.check dir task 3 2 0
        replicateM_ 2 (resumeWith findAnswer dir task Uninterrupted `shouldReturn` Rejected)
        Trial.check dir task 3 3 0

  around (withSystemTempDirectory "pending-tool") $
    it "does not consult the model provider for an interrupted lookup" $ \dir -> do
      let task = Job Receipted Agent 3 "fixture/v1"
          forbidden _ _ = fail "model receipt queried for a tool operation"
      initialize dir
      Trial.run dir task (Cut 2 AnswerReturned) Nothing
      resumeWith forbidden dir task Uninterrupted `shouldReturn` Held
      Trial.check dir task 2 1 1

  -- Even an otherwise valid OpenAI-shaped result and a known ID do not
  -- establish a lookup contract at a different origin.
  around (withSystemTempDirectory "ollama-receipt") $
    forM_ [(Agent, 1, AskSource), (Filing 1 100 120, 3, Draft)] $ \(scenario, n, purpose) ->
      it ("keeps " ++ show scenario ++ " held on Ollama after losing the answer") $ \dir -> do
        initialize dir
        let task = Job Opaque scenario 3 "fixture/v1"
        Trial.run dir task (Cut n AnswerReturned) Nothing
        before <- entries dir
        [(_, intent, Nothing)] <- pure (drop (n-1) before)
        forM_ [(OllamaResponses, Responses), (OllamaChat, Chat)] $ \(local, api) -> do
          let ticket = (ticketFor api purpose intent) {endpoint = local}
              result = case purpose of
                AskSource -> tool api "{\"source\":\"S1\"}"
                Draft -> draft api "(1,20,[\"A\",\"B\"])"
          captureId local (early api) `shouldBe` Nothing
          resumeWith (resolve ticket [fetch local result]) dir task Uninterrupted `shouldReturn` Held
        let native = object ["done" .= True, "done_reason" .= String "stop"]
        resumeWith (resolve (ticketFor Ollama purpose intent) [fetch Ollama native])
          dir task Uninterrupted `shouldReturn` Held
        entries dir `shouldReturn` before
        Trial.check dir task n (n-1) (3-n)
