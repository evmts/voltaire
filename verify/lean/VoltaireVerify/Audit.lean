/-
  VoltaireVerify.Audit — build-failing axiom and non-vacuity audit over every `VoltaireVerify` module.

  `#voltaire_audit` (dependency-free stand-in for zean's `#audit_proof`) walks the environment and
  fails `lake build` if:
    1. any declaration under `VoltaireVerify` is an `axiom` (custom axioms are forbidden);
    2. any theorem under `VoltaireVerify` (public, private or auto-generated) transitively depends on
       an axiom other than `propext`, `Quot.sound`, `Classical.choice` — this catches `sorryAx`
       (`sorry`/`admit`), `Lean.ofReduceBool` (`native_decide`) and `Lean.trustCompiler`;
    3. a public, source-written theorem has a `Prop` hypothesis in its signature but no
       `<name>_witness` theorem instantiating it (constructive non-vacuity).
  It then reports the exact counts, which are the numbers quoted in documentation.
-/
import Lean
import VoltaireVerify.Bytes
import VoltaireVerify.Hex
import VoltaireVerify.Address
import VoltaireVerify.Hardfork
import VoltaireVerify.Keccak
import VoltaireVerify.U256
import VoltaireVerify.Secp256k1
import VoltaireVerify.Rlp
import VoltaireVerify.Abi

namespace VoltaireVerify.Audit

open Lean Elab Command Meta

/-- The only axioms a Voltaire theorem may depend on (Lean's standard classical foundations). -/
def allowedAxioms : List Name := [``propext, ``Quot.sound, ``Classical.choice]

/-- Declarations belonging to the verification library (including private ones). -/
def inLibrary (n : Name) : Bool :=
  n.components.any (· == `VoltaireVerify) && !(`VoltaireVerify.Audit).isPrefixOf n

/-- Does the theorem statement take a `Prop` hypothesis (so it could be vacuous)? -/
def hasPropHypothesis (type : Expr) : MetaM Bool :=
  forallTelescope type fun xs _ => xs.anyM fun x => do isProp (← inferType x)

/-- Run the audit; `minTheorems` guards against silently dropping modules. -/
def runAudit (minTheorems : Nat) : CommandElabM Unit := do
  let env ← getEnv
  let (thms, axs) := env.constants.fold (init := (#[], #[])) fun (acc : Array Name × Array Name) n ci =>
    if !inLibrary n then acc
    else match ci with
      | .thmInfo _ => (acc.1.push n, acc.2)
      | .axiomInfo _ => (acc.1, acc.2.push n)
      | _ => acc
  unless axs.isEmpty do
    throwError m!"voltaire-audit: custom axioms declared: {axs}"
  let mut bad : Array MessageData := #[]
  let mut missing : Array Name := #[]
  let mut userPublic : Nat := 0
  let mut userPrivate : Nat := 0
  let mut witnesses : Nat := 0
  let mut hypothesisThms : Nat := 0
  for n in thms do
    for a in (← collectAxioms n) do
      unless allowedAxioms.contains a do
        bad := bad.push m!"{n} depends on {a}"
    let written := (← findDeclarationRanges? n).isSome
    if !written then continue
    if isPrivateName n then
      userPrivate := userPrivate + 1
      continue
    userPublic := userPublic + 1
    if n.toString.endsWith "_witness" then
      witnesses := witnesses + 1
      continue
    let ci ← getConstInfo n
    if (← liftTermElabM (hasPropHypothesis ci.type)) then
      hypothesisThms := hypothesisThms + 1
      unless env.contains (n.appendAfter "_witness") do
        missing := missing.push n
  unless bad.isEmpty do
    throwError m!"voltaire-audit: non-standard axioms:\n{MessageData.joinSep bad.toList "\n"}"
  unless missing.isEmpty do
    throwError m!"voltaire-audit: theorems with hypotheses but no `_witness`: {missing}"
  let main := userPublic - witnesses
  if main < minTheorems then
    throwError m!"voltaire-audit: only {main} theorems (expected ≥ {minTheorems}); was a module dropped?"
  logInfo m!"voltaire-audit: OK: {main} public theorems + {witnesses} non-vacuity witnesses + \
    {userPrivate} private lemmas; {hypothesisThms} hypothesis-carrying theorems all witnessed; \
    {thms.size} theorems (incl. auto-generated) use only propext/Quot.sound/Classical.choice"

/-- `#voltaire_audit n` fails the build unless the audit passes with at least `n` main theorems. -/
elab "#voltaire_audit " n:num : command => runAudit n.getNat

#voltaire_audit 150

end VoltaireVerify.Audit
