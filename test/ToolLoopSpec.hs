module ToolLoopSpec (spec) where

import Data.Either (isLeft)
import Data.IORef
import Numeric.Natural (Natural)
import Synaphe.AI
import Test.Hspec
import Test.QuickCheck (NonNegative(..), ioProperty, property)

rules :: Rules () () () ()
rules = Rules (Definition "budget-test" 1) (\_ _ -> Right ()) (\_ _ -> Right)

spec :: Spec
spec = describe "bounded Synaphe workflow" $ do
  it "counts each model or tool dispatch and replays without callbacks" $
    property $ \(NonNegative n) -> ioProperty (bounded (fromIntegral (n `mod` (30 :: Int))))
  it "preserves a failed tool's call ID and stops" $ do
    let call = Call "a" "lookup" "1"
        host = Host (\() _ -> pure (Right (RequestTool call))) (\_ () -> pure (Left "unavailable"))
    Right (result, trace) <- runLoop rules host (RunId 1) 4 ()
    result `shouldBe` ToolFailure call "unavailable"
    replay rules trace `shouldBe` Right result
    replay rules { definition = Definition "budget-test" 2 } trace `shouldSatisfy` isLeft
  it "rejects an empty call ID before invoking the tool" $ do
    let call = Call "" "lookup" "1"
        host = Host (\() _ -> pure (Right (RequestTool call))) (\_ () -> fail "unauthorized call")
    Right (result, _) <- runLoop rules host (RunId 1) 2 ()
    result `shouldBe` ToolRejected call InvalidCallId

bounded :: Natural -> IO Bool
bounded budget = do
  calls <- newIORef (0,0 :: Natural)
  let host = Host model tool
      model () exchanges = do
        modifyIORef' calls (\(m,t) -> (m+1,t))
        pure (Right (RequestTool (Call (show (length exchanges)) "lookup" "1")))
      tool _ () = modifyIORef' calls (\(m,t) -> (m,t+1)) >> pure (Right "evidence")
  Right (result, trace) <- runLoop rules host (RunId 1) budget ()
  observed <- readIORef calls
  pure (result == BudgetExhausted && replay rules trace == Right result &&
        observed == ((budget+1) `div` 2,budget `div` 2))
