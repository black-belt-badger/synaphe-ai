module InterruptedSpec (spec, run, runWith, check) where

import Control.Monad (forM_, replicateM_, when)
import Data.List (isPrefixOf)
import Journal (Cut(..), Job(..), Outcome(..), entries, initialize)
import Provider (Boundary(..), Mode(..), attempts, injectReceipt)
import Scenarios (Kind(..), Scenario(..), validAnswer)
import System.Environment (getExecutablePath)
import System.Exit (ExitCode(..))
import System.IO.Temp (withSystemTempDirectory)
import System.Process (readProcessWithExitCode)
import Test.Hspec (Expectation, Spec, around, describe, it, shouldBe, shouldReturn, shouldSatisfy)

filing :: Scenario
filing = Filing 1 100 120

job :: Mode -> Scenario -> Job
job mode scenario = Job mode scenario 3 "fixture/v1"

expected :: Scenario -> String
expected Agent = "provisional [S1]"
expected _ = "(1,20,[\"A\",\"B\"])"

steps :: Scenario -> [Kind]
steps Agent = [Model, Lookup, Model]
steps _ = [Lookup, Lookup, Model]

-- Observe only the child exit and its printed result. No cut or observer
-- information is supplied to a subsequent recovery invocation.
run :: FilePath -> Job -> Cut -> Maybe Outcome -> Expectation
run = runWith []

runWith :: [String] -> FilePath -> Job -> Cut -> Maybe Outcome -> Expectation
runWith flags dir task cut outcome = do
  executable <- getExecutablePath
  actual <- readProcessWithExitCode executable (["--caller", dir, show task, show cut] ++ flags) ""
  let wanted = case outcome of
        Nothing -> (ExitFailure 42, "", "")
        Just value -> (ExitSuccess, show value ++ "\n", "")
  actual `shouldBe` wanted

retry :: FilePath -> Job -> Outcome -> Expectation
retry dir task result = run dir task Uninterrupted (Just result)

-- Check each invocation in order. Each retained row
-- charges one slot. A NULL answer is still outstanding and consumes budget.
check :: FilePath -> Job -> Int -> Int -> Int -> Expectation
check dir (Job _ scenario budget _) sent observed remaining = do
  calls <- attempts dir
  local <- entries dir
  [(n, kind) | (n, kind, _, _, _) <- calls] `shouldBe`
    zip [1..] (map show (take sent (steps scenario)))
  map (\(n, _, _) -> n) local `shouldBe` [1 .. budget - remaining]
  [n | (n, _, Just _) <- local] `shouldBe` [1 .. observed]
  length [() | (_, _, Nothing) <- local] `shouldBe` budget - remaining - observed
  forM_ calls $ \(n, _, request, _, _) ->
    lookup n [(i, key) | (i, key, _) <- local] `shouldBe` Just request

matrix :: FilePath -> Job -> Int -> Boundary -> Expectation
matrix dir task@(Job mode scenario budget _) position point = do
  initialize dir
  run dir task (Cut position point) Nothing
  let prior = position - 1
      sent = if point == BeforeIntent || point == AfterIntent then prior else position
      charged = if point == BeforeIntent then prior else position
      observed = if point == ObservationSaved then position else prior
      recoverable = case point of
        BeforeIntent -> True
        ObservationSaved -> True
        ProviderDone -> mode == Receipted
        AnswerReturned -> mode == Receipted
        _ -> False
  check dir task sent observed (budget - charged)
  before <- entries dir
  logRows <- attempts dir
  when (sent == position) $ do
    [(_, _, _, body, done)] <- pure (drop prior logRows)
    let complete = if position == 1 then "lookup S1" else expected scenario
    if point == InStream
      then body `shouldSatisfy` (\s -> not (null s) && s /= complete && isPrefixOf s complete)
      else body `shouldBe` complete
    done `shouldBe` if point == BodyReady || point == InStream then 0 else 1
  replicateM_ 2 $
    if recoverable then do
      retry dir task (Finished (expected scenario))
      check dir task 3 3 0
      (take observed <$> entries dir) `shouldReturn` take observed before
    else do
      retry dir task Held
      check dir task sent observed (budget - charged)
      entries dir `shouldReturn` before

spec :: Spec
spec = around (withSystemTempDirectory "interrupted") $ do
  forM_ [(Agent, 1), (Agent, 3), (filing, 3)] $ \(scenario, position) ->
    describe (show scenario ++ " model " ++ show position) $
      forM_ [Opaque, Receipted] $ \mode ->
        forM_ [minBound .. maxBound] $ \point ->
          it (show mode ++ " at " ++ show point) $ \dir ->
            matrix dir (job mode scenario) position point

  forM_ [Agent, filing] $ \scenario -> describe (show scenario ++ " controls") $ do
    forM_ [Opaque, Receipted] $ \mode ->
      it (show mode ++ " finishes once and replays twice") $ \dir -> do
        initialize dir
        let task = job mode scenario
        replicateM_ 3 $ do
          retry dir task (Finished (expected scenario))
          check dir task 3 3 0

    it "cannot distinguish an unsent intent from a lost opaque answer locally" $ \dir ->
      withSystemTempDirectory "lost" $ \other -> do
        let task = job Opaque scenario
        initialize dir
        initialize other
        run dir task (Cut 3 AfterIntent) Nothing
        run other task (Cut 3 AnswerReturned) Nothing
        check dir task 2 2 0
        check other task 3 2 0
        state <- entries dir
        entries other `shouldReturn` state

    it "holds a plausible body until a matching late terminal receipt arrives" $ \dir -> do
      initialize dir
      let task = job Receipted scenario
      run dir task (Cut 3 BodyReady) Nothing
      [(_, _, request, body, 0)] <- drop 2 <$> attempts dir
      -- Broken control: even the application validator accepts the body
      -- despite there being no terminal event. It cannot certify completion.
      validAnswer scenario body `shouldBe` True
      retry dir task Held
      check dir task 3 2 0
      injectReceipt dir 3 request "complete" body
      replicateM_ 2 $ do
        retry dir task (Finished (expected scenario))
        check dir task 3 3 0

    forM_ ["partial", "cancelled", "other-request"] $ \label ->
      it ("holds a valid body with receipt status or binding " ++ label) $ \dir -> do
        initialize dir
        let task = job Receipted scenario
        run dir task (Cut 3 BodyReady) Nothing
        [(_, _, request, body, 0)] <- drop 2 <$> attempts dir
        if label == "other-request"
          then injectReceipt dir 3 (request ++ "/other") "complete" body
          else injectReceipt dir 3 request label body
        replicateM_ 2 $ do
          retry dir task Held
          check dir task 3 2 0

    it "rejects a matching terminal reply that cites the wrong evidence" $ \dir -> do
      initialize dir
      let task = job Receipted scenario
          unsupported = case scenario of
            Agent -> "provisional [S2]"
            _ -> "(1,20,[\"A\",\"C\"])"
      run dir task (Cut 3 InStream) Nothing
      [(_, _, request, _, 0)] <- drop 2 <$> attempts dir
      injectReceipt dir 3 request "complete" unsupported
      replicateM_ 2 $ do
        retry dir task Rejected
        check dir task 3 3 0

    it "retains its charged budget across restarts" $ \dir -> do
      initialize dir
      let limited = Job Receipted scenario 2 "fixture/v1"
      replicateM_ 2 $ do
        retry dir limited Exhausted
        check dir limited 2 2 0

  it "recovers both model calls across successive exits with one lookup" $ \dir -> do
    initialize dir
    let task = job Receipted Agent
    run dir task (Cut 1 ProviderDone) Nothing
    check dir task 1 0 2
    run dir task (Cut 3 AnswerReturned) Nothing
    check dir task 3 2 0
    replicateM_ 2 $ do
      retry dir task (Finished (expected Agent))
      check dir task 3 3 0

  it "refuses another filing's receipt even when the answer bytes agree" $ \dir ->
    withSystemTempDirectory "another" $ \other -> do
      initialize dir
      initialize other
      let original = job Receipted filing
          different = job Receipted (Filing 1 101 121)
      run dir original (Cut 3 BodyReady) Nothing
      run other different (Cut 3 ProviderDone) Nothing
      [(_, _, foreignRequest, body, 1)] <- drop 2 <$> attempts other
      body `shouldBe` expected filing
      injectReceipt dir 3 foreignRequest "complete" body
      retry dir original Held
      check dir original 3 2 0

  it "checks the original request before recovering the pending filing answer" $ \dir -> do
    initialize dir
    let original = job Receipted filing
    run dir original (Cut 3 ProviderDone) Nothing
    before <- entries dir
    forM_ [ job Receipted Agent, job Receipted (Filing 2 100 120), job Receipted (Filing 2 100 130)
          , job Receipted (Filing 1 100 130), Job Receipted filing 4 "fixture/v1"
          , Job Receipted filing 3 "fixture/v2", job Opaque filing ] $ \changed -> do
      retry dir changed Conflict
      entries dir `shouldReturn` before
      check dir original 3 2 0
    retry dir original (Finished (expected filing))
    check dir original 3 3 0
