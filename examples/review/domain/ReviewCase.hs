module ReviewCase (Document(..), Tool(..), Draft(..), Proposal(..), rules) where

import Synaphe.AI

data Document = Document Int [(String,String)] deriving Eq
data Tool = Lookup String deriving Eq
data Draft = Draft (Maybe Int) String String deriving Eq
data Proposal = Proposal Int String String deriving (Eq,Show)

rules :: Rules Document Tool Draft Proposal
rules = Rules (Definition "bulletin-review" 1) resolve validate
  where
    resolve (Document _ sources) call
      | toolName call /= "lookup" = Left UnknownTool
      | Just source <- lookup (arguments call) sources = Right (Lookup source)
      | otherwise = Left (InvalidArguments "unknown source")
    validate (Document revision sources) _ (Draft rev citation statement)
      | rev /= Just revision = Left "missing or stale revision"
      | null statement = Left "empty correction"
      | lookup citation sources /= Just statement = Left "unsupported citation"
      | otherwise = Right (Proposal revision citation statement)
