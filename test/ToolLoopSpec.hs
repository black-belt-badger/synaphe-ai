module ToolLoopSpec (spec) where

import Test.Hspec (Spec, describe, it)
import Test.QuickCheck (property)

-- A scripted model fixture makes the first final answer a stopping point.
data Reply = Tool Int | Final Int

toolRequests :: [Reply] -> [Int]
toolRequests [] = []
toolRequests (Final _ : _) = []
toolRequests (Tool key : rest) = key : toolRequests rest

spec :: Spec
spec = describe "scripted tool loop" $
  it "keeps requests in order and ignores every request after the answer" $
    property stopsAtAnswer

stopsAtAnswer :: [Int] -> Int -> [Int] -> Bool
stopsAtAnswer before answer after =
  toolRequests (map Tool before ++ [Final answer] ++ map Tool after) == before
