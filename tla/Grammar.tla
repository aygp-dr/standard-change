------------------------------ MODULE Grammar ------------------------------
(***************************************************************************)
(* THE RELEASE GRAMMAR: a person says a verb, the runner answers with its   *)
(* participle. research/findings/release-grammar.org, README §What each     *)
(* verb does. One PR is enough: the grammar is per change.                 *)
(*                                                                         *)
(*   release:start     -> release:started    the driver took the change     *)
(*   release:end       -> release:ended      closed, OR settled and merged  *)
(*   release:skip      -> release:skipped    merged, nothing deployed       *)
(*   release:hold      -> release:held       promotion refused under hold   *)
(*   release:schedule  -> release:scheduled  a window was booked            *)
(*                                                                         *)
(* Labels.tla models the berth, the estate and the lifecycle at 25M states; *)
(* adding five participles there multiplies that. This module models only  *)
(* the verb/participle contract, small enough to check on every run.       *)
(*                                                                         *)
(* Five CONSTANTS, one per rule. tla/check.sh flips each to FALSE and TLC   *)
(* must name the invariant it protects; sim/grammar_sim.py is the same      *)
(* machine in Python and must agree.                                       *)
(***************************************************************************)
EXTENDS Naturals, FiniteSets

CONSTANTS
    AnswerGuard,   \* the runner writes a participle only for a verb a person said
    SkipGuard,     \* skipped only when nothing deployed (unaffected.sh: no app:*)
    HoldGuard,     \* promote.yml: no promotion while release:hold is on
    EndSettles,    \* scheduler: release:end on a promoted change settles, not closes
    ScheduleBooks  \* scheduler: release:scheduled is written only with a window booked

Verbs == {"start", "end", "skip", "hold", "schedule"}
Participle == [v \in Verbs |-> CASE v = "start"    -> "started"
                                 [] v = "end"      -> "ended"
                                 [] v = "skip"     -> "skipped"
                                 [] v = "hold"     -> "held"
                                 [] v = "schedule" -> "scheduled"]
Participles == {Participle[v] : v \in Verbs}

VARIABLES
    said,       \* verbs on the PR now (a person's labels)
    everSaid,   \* history: every verb a person has said
    answered,   \* participles on the PR now (the runner's labels)
    booked,     \* a window is reserved
    deployed,   \* staging took the change
    promoted,   \* production took the change
    merged,     \* main took the change
    closed,     \* closed unmerged (abort.sh)
    badPromote  \* history: promoted while release:hold was on

vars == <<said, everSaid, answered, booked, deployed, promoted, merged, closed, badPromote>>

Done == merged \/ closed

Init ==
    /\ said = {} /\ everSaid = {} /\ answered = {}
    /\ booked = FALSE /\ deployed = FALSE /\ promoted = FALSE
    /\ merged = FALSE /\ closed = FALSE /\ badPromote = FALSE

\* A person says a verb, or lifts one.
Say(v) ==
    /\ ~Done /\ v \notin said
    /\ said' = said \cup {v} /\ everSaid' = everSaid \cup {v}
    /\ UNCHANGED <<answered, booked, deployed, promoted, merged, closed, badPromote>>

Lift(v) ==
    /\ ~Done /\ v \in said
    /\ said' = said \ {v}
    /\ UNCHANGED <<everSaid, answered, booked, deployed, promoted, merged, closed, badPromote>>

\* release:schedule -> book a window, answer release:scheduled.
Book ==
    /\ ~Done /\ "schedule" \in said /\ ~booked
    /\ said' = said \ {"schedule"}
    /\ booked' = ScheduleBooks   \* off: answers without booking (#92's shape)
    /\ answered' = (answered \ {"started"}) \cup {"scheduled"}
    /\ UNCHANGED <<everSaid, deployed, promoted, merged, closed, badPromote>>

\* release:start -> the driver takes the change and deploys to staging.
Start ==
    /\ ~Done /\ "start" \in said /\ ~deployed
    /\ said' = said \ {"start"}
    /\ answered' = answered \cup {"started"}
    /\ deployed' = TRUE
    /\ UNCHANGED <<everSaid, booked, promoted, merged, closed, badPromote>>

\* promote.yml at the moment of promoting: under a hold it answers held.
RefuseUnderHold ==
    /\ ~Done /\ deployed /\ ~promoted /\ "hold" \in said /\ "held" \notin answered
    /\ answered' = answered \cup {"held"}
    /\ UNCHANGED <<said, everSaid, booked, deployed, promoted, merged, closed, badPromote>>

Promote ==
    /\ ~Done /\ deployed /\ ~promoted
    /\ HoldGuard => "hold" \notin said
    /\ promoted' = TRUE
    /\ badPromote' = (badPromote \/ "hold" \in said)
    /\ answered' = answered \ {"held"}
    /\ UNCHANGED <<said, everSaid, booked, deployed, merged, closed>>

\* settle.sh: production converged -> merge.
Settle ==
    /\ ~Done /\ promoted
    /\ merged' = TRUE
    /\ UNCHANGED <<said, everSaid, answered, booked, deployed, promoted, closed, badPromote>>

\* release:skip -> unaffected.sh merges, answers skipped. Only for a change
\* that never deployed (the labeller attached no app:*).
Skip ==
    /\ ~Done /\ "skip" \in said
    /\ SkipGuard => ~deployed
    /\ said' = said \ {"skip"}
    /\ answered' = answered \cup {"skipped"}
    /\ merged' = TRUE
    /\ UNCHANGED <<everSaid, booked, deployed, promoted, closed, badPromote>>

\* release:end -> settle and merge if production took it, otherwise close.
End ==
    /\ ~Done /\ "end" \in said
    /\ said' = said \ {"end"}
    /\ IF promoted /\ EndSettles
         THEN /\ merged' = TRUE /\ closed' = FALSE
              /\ answered' = answered
         ELSE /\ closed' = TRUE /\ merged' = FALSE
              /\ answered' = answered \cup {"ended"}
    /\ UNCHANGED <<everSaid, booked, deployed, promoted, badPromote>>

\* A runner that writes a participle nobody asked for -- possible only with
\* AnswerGuard off. This is the defect a dead runner's leftovers, or a
\* second runner guessing, would produce (experiment 024 F4).
Spurious(p) ==
    /\ ~AnswerGuard /\ ~Done /\ p \notin answered
    /\ answered' = answered \cup {p}
    /\ UNCHANGED <<said, everSaid, booked, deployed, promoted, merged, closed, badPromote>>

Next ==
    \/ \E v \in Verbs : Say(v) \/ Lift(v)
    \/ Book \/ Start \/ RefuseUnderHold \/ Promote \/ Settle \/ Skip \/ End
    \/ \E p \in Participles : Spurious(p)

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ said \subseteq Verbs /\ everSaid \subseteq Verbs
    /\ answered \subseteq Participles
    /\ {booked, deployed, promoted, merged, closed, badPromote} \subseteq BOOLEAN

\* Every participle answers a verb a person said.        [AnswerGuard]
NoAnswerWithoutVerb ==
    \A v \in Verbs : Participle[v] \in answered => v \in everSaid

\* skipped means merged with nothing deployed.             [SkipGuard]
SkippedNeverDeployed ==
    "skipped" \in answered => (merged /\ ~deployed)

\* Production never took a change while it was held.      [HoldGuard]
NoPromoteUnderHold == ~badPromote

\* A change production serves is never closed unmerged.   [EndSettles]
NoProductionAheadOfMain == closed => ~promoted

\* scheduled means a window exists. An answer is a record of an act,
\* never a reassurance.                                   [ScheduleBooks]
ScheduledMeansBooked ==
    "scheduled" \in answered => booked

=============================================================================
