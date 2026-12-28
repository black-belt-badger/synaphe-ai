-- | A finite model and tool workflow. The application supplies read-only tools,
-- context and a pure validator for its own proposal type.
module Synaphe.AI
  ( Call(..), Exchange(..), Reply(..), ToolRejection(..), Outcome(..)
  , Rules(..), Host(..), Trace, RunId(..), Definition(..), runLoop, replay
  ) where

import Numeric.Natural (Natural)
import Synaphe (Definition(..))
import qualified Synaphe as S
import Synaphe.Deterministic (RunId(..))
import qualified Synaphe.Deterministic as D

-- | A call ID is unique within one run. Arguments use the caller's wire format.
data Call = Call { callId :: String, toolName :: String, arguments :: String }
  deriving (Eq, Show)
data Exchange = Exchange Call String deriving (Eq, Show)
data Reply draft = RequestTool Call | Propose draft | NeedEvidence String | Refuse String
  deriving (Eq, Show)
data ToolRejection = UnknownTool | InvalidArguments String | InvalidCallId | RepeatedCallId
  deriving (Eq, Show)
data Outcome proposal = Proposed proposal | InsufficientEvidence String | Refused String
                      | ProviderFailure String | ToolFailure Call String
                      | ToolRejected Call ToolRejection | InvalidProposal String | BudgetExhausted
  deriving (Eq, Show)

-- | Version the definition when tool decoding or validation semantics change.
data Rules context tool draft proposal = Rules
  { definition :: Definition
  , resolveTool :: context -> Call -> Either ToolRejection tool
  , validateProposal :: context -> [Exchange] -> draft -> Either String proposal
  }

-- | Expected adapter errors travel through Either. Each callback consumes one step.
data Host m context tool draft = Host
  { callModel :: context -> [Exchange] -> m (Either String (Reply draft))
  , callTool :: Call -> tool -> m (Either String String)
  }

data Stage context = Stage context Natural [Exchange] deriving (Eq, Show)
data Action tool = Ask | Invoke Call tool deriving (Eq, Show)
data Event draft = ModelAnswer (Either String (Reply draft)) | ToolAnswer (Either String String)
  deriving (Eq, Show)
type History context tool draft proposal =
  D.History (context,Natural) (Stage context) (Event draft) (Action tool) String (Outcome proposal)
newtype Trace context tool draft proposal = Trace (History context tool draft proposal)

workflow :: Rules context tool draft proposal
         -> S.Workflow (context,Natural) (Stage context) (Event draft) (Action tool) String (Outcome proposal)
workflow rules = S.Workflow (definition rules) begin step S.noSettlement (const policy)
  where
    policy = S.Policy S.MustResolve S.NoRepeat
    begin _ (context, budget) = Right (schedule context budget [] Ask)
    schedule _ 0 _ _ = S.Complete BudgetExhausted
    schedule context remaining exchanges action =
      S.Await (Stage context (remaining-1) exchanges)
        [S.send (S.Label ("step/" ++ show remaining)) policy action]
    step _ (Stage context remaining exchanges) cause = case cause of
      S.Answer _ Ask (ModelAnswer reply) -> Right $ case reply of
        Left err -> S.Complete (ProviderFailure err)
        Right (NeedEvidence reason) -> S.Complete (InsufficientEvidence reason)
        Right (Refuse reason) -> S.Complete (Refused reason)
        Right (Propose draft) -> S.Complete $
          either InvalidProposal Proposed (validateProposal rules context (reverse exchanges) draft)
        Right (RequestTool call)
          | null (callId call) -> reject call InvalidCallId
          | any (sameId call) exchanges -> reject call RepeatedCallId
          | otherwise -> case resolveTool rules context call of
              Left reason -> reject call reason
              Right tool -> schedule context remaining exchanges (Invoke call tool)
      S.Answer _ (Invoke call _) (ToolAnswer result) -> Right $ case result of
        Left err -> S.Complete (ToolFailure call err)
        Right value -> schedule context remaining (Exchange call value : exchanges) Ask
      _ -> Left "observation does not match pending action"
    reject call reason = S.Complete (ToolRejected call reason)
    sameId call (Exchange previous _) = callId call == callId previous

-- | Drive one engine session in memory. The budget counts model and tool calls
-- together. The returned history includes the context supplied at startup.
runLoop :: (Monad m, Eq draft) => Rules context tool draft proposal -> Host m context tool draft
        -> RunId -> Natural -> context
        -> m (Either String (Outcome proposal, Trace context tool draft proposal))
runLoop rules host rid budget context = case D.start (workflow rules) rid 0 (context,budget) of
  Left err -> pure (Left (show err))
  Right session -> drive session
  where
    drive session = case D.status (D.snapshot session) of
      D.Finished result -> pure (Right (result, Trace (D.history session)))
      D.Faulted _ fault -> pure (Left (show fault))
      D.Waiting (Stage ctx _ exchanges) -> case D.ready (D.snapshot session) of
        [(key, action)] -> case claim session key of
          Left err -> pure (Left err)
          Right sending -> do
            event <- case action of
              Ask -> ModelAnswer <$> callModel host ctx (reverse exchanges)
              Invoke call tool -> ToolAnswer <$> callTool host call tool
            case D.advance sending (D.At 0 (D.Reply key event)) of
              Left err -> pure (Left (show err))
              Right (next,_) -> drive next
        _ -> pure (Left "expected one pending action")
    claim session key = case D.advance session (D.At 0 (D.Claim key)) of
      Right (claimed,Just attempt) -> case D.advance claimed (D.At 0 (D.BeginDispatch key (D.attemptNumber attempt))) of
        Right (sending,Nothing) -> Right sending
        Right _ -> Left "unexpected dispatch handoff"
        Left err -> Left (show err)
      Right _ -> Left "missing dispatch handoff"
      Left err -> Left (show err)

-- | Validate recorded turns with the engine and the same pure rules.
replay :: (Eq context, Eq tool, Eq draft, Eq proposal) => Rules context tool draft proposal
       -> Trace context tool draft proposal -> Either String (Outcome proposal)
replay rules (Trace saved) = case D.restore (workflow rules) saved of
  Left err -> Left (show err)
  Right session -> case D.status (D.snapshot session) of
    D.Finished result -> Right result
    _ -> Left "incomplete loop history"
