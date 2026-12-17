---- MODULE PasswordChangeLogout ----
(***************************************************************************)
(* Promise: once a password change or password reset of a user commits,   *)
(* no session token issued on the strength of the old password can still   *)
(* authenticate that user.                                                 *)
(*                                                                         *)
(* One user (one JWT subject). Every action below is one indivisible step  *)
(* in the code; the comment on each names the code. Postgres runs at READ  *)
(* COMMITTED (Ecto default). Rows written inside a transaction are only     *)
(* visible to other processes at commit. Password-change transactions      *)
(* serialize on the users row lock.                                        *)
(*                                                                         *)
(* CodeFacts is generated from the compiled Tengu.Accounts.User by         *)
(* scripts/extract_facts.exs, so config changes in user.ex/token.ex reach   *)
(* the model without editing it.                                           *)
(***************************************************************************)
EXTENDS Naturals, FiniteSets, Sequences, CodeFacts

CONSTANTS
    SignIns,      \* concurrent sign-in requests, e.g. {"s1", "s2"}
    Resets,       \* concurrent reset_password_with_token requests sharing one reset link
    MaxChanges    \* how many change_password calls the owner makes

Owner == "owner"
Procs == SignIns \cup Resets \cup {Owner}

\* Token jtis. A session that existed before anything happened, the emailed
\* reset token, and the tokens each request can mint.
PreSession == <<"pre", "session">>
ResetLink  == <<"pre", "reset_link">>
First(s)   == <<s, "first">>     \* user or sign_in token minted by the password check
Exchanged(s) == <<s, "session">> \* user token minted by sign_in_with_token
ResetSession(r) == <<r, "session">> \* user token minted by the reset's GenerateTokenChange
Jtis == {PreSession, ResetLink}
        \cup {First(s) : s \in SignIns} \cup {Exchanged(s) : s \in SignIns}
        \cup {ResetSession(r) : r \in Resets}

\* Values of the tokens.purpose column. "none" = no row.
Purposes == {"none", "user", "sign_in", "revocation"}
\* What kind of JWT the client holds. "reset" carries the "act" claim, which
\* both load_from_session and load_from_bearer reject.
Claims == {"none", "user", "sign_in", "reset"}

VARIABLES
    epoch,     \* committed password version (users.hashed_password)
    passed,    \* password-change transactions that have reached their revoke-all point
    row,       \* committed tokens.purpose per jti
    jwt,       \* JWT the client holds per jti
    basis,     \* password version whose check justified the token
    born,      \* value of `passed` when the token was minted
    lock,      \* holder of the users row lock (open password transaction), or "free"
    txRevoke,  \* jtis the open transaction has set to "revocation" (rows locked, uncommitted)
    txIns,     \* jtis the open transaction has inserted as "user" (uncommitted)
    txIssue,   \* jtis the open transaction will hand to its client on commit
    pc,
    seen,      \* per sign-in: password version its check saw
    seenX,     \* per sign-in: password version the sign_in_with_token query read
    changes,   \* change_password calls made by the owner
    commitEpoch \* per reset: epoch it committed

vars == <<epoch, passed, row, jwt, basis, born, lock, txRevoke, txIns, txIssue,
          pc, seen, seenX, changes, commitEpoch>>

\* LogOutEverywhere.Action filters: purpose in include_purposes (if set),
\* purpose not in exclude_purposes; RevokeAllStoredForSubjectChange filters
\* subject == ^subject and sets purpose "revocation".
Revocable(p) == p /= "none" /\ p \notin ExcludedPurposes
                /\ (IncludeAllPurposes \/ p \in IncludedPurposes)

\* Plug.Helpers.authenticate_resource_from_session / retrieve_from_bearer:
\* Jwt.verify (validate_jti: no "revocation" row for the jti), no "act" claim,
\* and, with require_token_presence_for_authentication?, get_token(jti, purpose "user").
Live(j) == /\ jwt[j] = "user"
           /\ IF RequireTokenPresence THEN row[j] = "user" ELSE row[j] /= "revocation"

Init ==
    /\ epoch = 0 /\ passed = 0
    /\ row = [j \in Jtis |-> CASE j = PreSession /\ StoreAllTokens -> "user"
                               [] j = ResetLink /\ StoreAllTokens -> "user"   \* reset_token_for stores with default purpose :user
                               [] OTHER -> "none"]
    /\ jwt = [j \in Jtis |-> CASE j = PreSession -> "user"
                               [] j = ResetLink -> "reset"
                               [] OTHER -> "none"]
    /\ basis = [j \in Jtis |-> 0]
    /\ born = [j \in Jtis |-> 0]
    /\ lock = "free" /\ txRevoke = {} /\ txIns = {} /\ txIssue = {}
    /\ pc = [p \in Procs |-> "idle"]
    /\ seen = [s \in SignIns |-> 0]
    /\ seenX = [s \in SignIns |-> 0]
    /\ changes = 0
    /\ commitEpoch = [r \in Resets |-> 0]

\* Snapshot of the single UPDATE statement Ash.bulk_update(:revoke_all_stored_for_subject,
\* strategy: [:atomic, ...]) issues: committed rows plus the transaction's own inserts.
RevokeAllSet == {j \in Jtis : Revocable(row[j])}
                \cup {j \in txIns : Revocable("user")}

---------------------------------------------------------------------------
\* change_password (owner), one transaction.

\* Ash.update: BEGIN; HashPasswordChange before_action; UPDATE users (row lock).
ChangeUpdatesHash ==
    /\ pc[Owner] = "idle" /\ changes < MaxChanges /\ lock = "free"
    /\ lock' = Owner /\ changes' = changes + 1
    /\ pc' = [pc EXCEPT ![Owner] = "hash_updated"]
    /\ UNCHANGED <<epoch, passed, row, jwt, basis, born, txRevoke, txIns, txIssue, seen, seenX, commitEpoch>>

\* OnPasswordChange after_action -> LogOutEverywhere.Action -> revoke-all UPDATE.
ChangeRevokesAll ==
    /\ pc[Owner] = "hash_updated"
    /\ passed' = passed + 1
    /\ txRevoke' = IF ChangePasswordRevokes THEN RevokeAllSet ELSE {}
    /\ pc' = [pc EXCEPT ![Owner] = "revoked"]
    /\ UNCHANGED <<epoch, row, jwt, basis, born, lock, txIns, txIssue, seen, seenX, changes, commitEpoch>>

ChangeCommits ==
    /\ pc[Owner] = "revoked"
    /\ epoch' = epoch + 1
    /\ row' = [j \in Jtis |-> IF j \in txRevoke THEN "revocation" ELSE row[j]]
    /\ lock' = "free" /\ txRevoke' = {}
    /\ pc' = [pc EXCEPT ![Owner] = "idle"]
    /\ UNCHANGED <<passed, jwt, basis, born, txIns, txIssue, seen, seenX, changes, commitEpoch>>

---------------------------------------------------------------------------
\* Password.Actions.reset -> reset_password_with_token, one transaction.

\* Jwt.verify in Password.Actions.reset and ResetTokenValidation, both before
\* the transaction: the reset link's jti has no "revocation" row.
ResetValidatesLink(r) ==
    /\ pc[r] = "idle"
    /\ pc' = [pc EXCEPT ![r] = IF row[ResetLink] /= "revocation" THEN "validated" ELSE "rejected"]
    /\ UNCHANGED <<epoch, passed, row, jwt, basis, born, lock, txRevoke, txIns, txIssue, seen, seenX, changes, commitEpoch>>

\* BEGIN; HashPasswordChange; UPDATE users (waits for the users row lock).
ResetUpdatesHash(r) ==
    /\ pc[r] = "validated" /\ lock = "free"
    /\ lock' = r
    /\ pc' = [pc EXCEPT ![r] = "hash_updated"]
    /\ UNCHANGED <<epoch, passed, row, jwt, basis, born, txRevoke, txIns, txIssue, seen, seenX, changes, commitEpoch>>

\* GenerateTokenChange after_action: Jwt.token_for_user stores a "user" row in
\* this transaction. ResetRevokeBeforeIssue: OnPasswordChange is an action change
\* listed before GenerateTokenChange (after_action hooks run in list order), so
\* revoke-all runs first. Otherwise OnPasswordChange is global and runs after it.
ResetIssuesSession(r) ==
    /\ pc[r] = IF ResetRevokeBeforeIssue THEN "revoked" ELSE "hash_updated"
    /\ IF ResetIssuesToken
         THEN /\ txIns' = IF StoreAllTokens THEN txIns \cup {ResetSession(r)} ELSE txIns
              /\ txIssue' = txIssue \cup {ResetSession(r)}
              /\ basis' = [basis EXCEPT ![ResetSession(r)] = epoch + 1]
              /\ born' = [born EXCEPT ![ResetSession(r)] = passed]
         ELSE UNCHANGED <<txIns, txIssue, basis, born>>
    /\ pc' = [pc EXCEPT ![r] = IF ResetRevokeBeforeIssue THEN "issued_last" ELSE "session_issued"]
    /\ UNCHANGED <<epoch, passed, row, jwt, lock, txRevoke, seen, seenX, changes, commitEpoch>>

\* OnPasswordChange after_action -> revoke-all UPDATE (sees this transaction's own inserts).
ResetRevokesAll(r) ==
    /\ pc[r] = IF ResetRevokeBeforeIssue THEN "hash_updated" ELSE "session_issued"
    /\ passed' = passed + 1
    /\ txRevoke' = IF ResetRevokes THEN RevokeAllSet ELSE {}
    /\ pc' = [pc EXCEPT ![r] = "revoked"]
    /\ UNCHANGED <<epoch, row, jwt, basis, born, lock, txIns, txIssue, seen, seenX, changes, commitEpoch>>

\* Password.Actions.reset after_action: TokenResource.revoke(reset link), unconditional upsert.
ResetRevokesLink(r) ==
    /\ pc[r] = IF ResetRevokeBeforeIssue THEN "issued_last" ELSE "revoked"
    /\ txRevoke' = txRevoke \cup {ResetLink}
    /\ pc' = [pc EXCEPT ![r] = "link_revoked"]
    /\ UNCHANGED <<epoch, passed, row, jwt, basis, born, lock, txIns, txIssue, seen, seenX, changes, commitEpoch>>

ResetCommits(r) ==
    /\ pc[r] = "link_revoked"
    /\ epoch' = epoch + 1
    /\ row' = [j \in Jtis |-> IF j \in txRevoke THEN "revocation"
                               ELSE IF j \in txIns THEN "user" ELSE row[j]]
    /\ jwt' = [j \in Jtis |-> IF j \in txIssue THEN "user" ELSE jwt[j]]
    /\ commitEpoch' = [commitEpoch EXCEPT ![r] = epoch + 1]
    /\ lock' = "free" /\ txRevoke' = {} /\ txIns' = {} /\ txIssue' = {}
    /\ pc' = [pc EXCEPT ![r] = "done"]
    /\ UNCHANGED <<passed, basis, born, seen, seenX, changes>>

---------------------------------------------------------------------------
\* sign_in_with_password, no transaction. Whoever signs in knows the password
\* that is committed when SignInPreparation reads the user.

\* SignInPreparation: read user (committed hash), bcrypt valid?. The token type
\* is :user (AuthController password route, GraphQL) or :sign_in (LiveView form).
PasswordChecked(s) ==
    /\ pc[s] = "idle"
    /\ seen' = [seen EXCEPT ![s] = epoch]
    /\ \E flow \in (IF SignInTokensEnabled THEN {"user", "sign_in"} ELSE {"user"}) :
         pc' = [pc EXCEPT ![s] = "checked_" \o flow]
    /\ UNCHANGED <<epoch, passed, row, jwt, basis, born, lock, txRevoke, txIns, txIssue, seenX, changes, commitEpoch>>

\* Jwt.token_for_user -> maybe_store_token -> store_token (its own autocommit insert).
\* Without SignInRechecks the action returns the token to the client right away.
TokenStored(s) ==
    /\ pc[s] \in {"checked_user", "checked_sign_in"}
    /\ LET p == IF pc[s] = "checked_user" THEN "user" ELSE "sign_in" IN
         /\ jwt' = IF SignInRechecks THEN jwt ELSE [jwt EXCEPT ![First(s)] = p]
         /\ row' = IF StoreAllTokens THEN [row EXCEPT ![First(s)] = p] ELSE row
         /\ pc' = [pc EXCEPT ![s] = IF SignInRechecks THEN "stored_" \o p
                                     ELSE IF p = "user" THEN "done" ELSE "holding_sign_in"]
    /\ basis' = [basis EXCEPT ![First(s)] = seen[s]]
    /\ born' = [born EXCEPT ![First(s)] = passed]
    /\ UNCHANGED <<epoch, passed, lock, txRevoke, txIns, txIssue, seen, seenX, changes, commitEpoch>>

\* RecheckPasswordAfterSignIn after_action (last hook of sign_in_with_password):
\* SELECT hashed_password ... FOR SHARE waits while a password transaction holds
\* the users row lock, then reads the committed hash. If it differs from the one
\* the check read, TokenResource.revoke and fail: the client never gets the token.
SignInRecheck(s) ==
    /\ pc[s] \in {"stored_user", "stored_sign_in"} /\ lock = "free"
    /\ LET p == IF pc[s] = "stored_user" THEN "user" ELSE "sign_in" IN
         IF epoch = seen[s]
           THEN /\ jwt' = [jwt EXCEPT ![First(s)] = p]
                /\ pc' = [pc EXCEPT ![s] = IF p = "user" THEN "done" ELSE "holding_sign_in"]
                /\ UNCHANGED row
           ELSE /\ row' = [row EXCEPT ![First(s)] = "revocation"]
                /\ pc' = [pc EXCEPT ![s] = "rejected"]
                /\ UNCHANGED jwt
    /\ UNCHANGED <<epoch, passed, basis, born, lock, txRevoke, txIns, txIssue, seen, seenX, changes, commitEpoch>>

\* sign_in_with_token: SignInWithTokenPreparation before_action Jwt.verify (no revocation row).
ExchangeVerifies(s) ==
    /\ pc[s] = "holding_sign_in"
    /\ pc' = [pc EXCEPT ![s] = IF row[First(s)] /= "revocation" THEN "verified" ELSE "rejected"]
    /\ UNCHANGED <<epoch, passed, row, jwt, basis, born, lock, txRevoke, txIns, txIssue, seen, seenX, changes, commitEpoch>>

\* The read query itself: SELECT the user by the token's subject (committed hash).
ExchangeReads(s) ==
    /\ pc[s] = "verified"
    /\ seenX' = [seenX EXCEPT ![s] = epoch]
    /\ pc' = [pc EXCEPT ![s] = "read"]
    /\ UNCHANGED <<epoch, passed, row, jwt, basis, born, lock, txRevoke, txIns, txIssue, seen, changes, commitEpoch>>

\* revoke_sign_in_token: TokenResource.revoke(single_use?: true), an upsert with
\* upsert_condition purpose != "revocation". It waits on a row the open
\* revoke-all UPDATE has locked, then re-reads the committed row.
ExchangeConsumes(s) ==
    /\ pc[s] = "read" /\ First(s) \notin txRevoke
    /\ IF row[First(s)] = "revocation"
         THEN /\ pc' = [pc EXCEPT ![s] = "rejected"] /\ UNCHANGED row
         ELSE /\ row' = [row EXCEPT ![First(s)] = "revocation"]
              /\ pc' = [pc EXCEPT ![s] = "consumed"]
    /\ UNCHANGED <<epoch, passed, jwt, basis, born, lock, txRevoke, txIns, txIssue, seen, seenX, changes, commitEpoch>>

\* verify_result: Jwt.token_for_user stores a fresh "user" token (autocommit insert).
ExchangeIssues(s) ==
    /\ pc[s] = "consumed"
    /\ jwt' = IF ExchangeRechecks THEN jwt ELSE [jwt EXCEPT ![Exchanged(s)] = "user"]
    /\ row' = IF StoreAllTokens THEN [row EXCEPT ![Exchanged(s)] = "user"] ELSE row
    /\ basis' = [basis EXCEPT ![Exchanged(s)] = basis[First(s)]]
    /\ born' = [born EXCEPT ![Exchanged(s)] = passed]
    /\ pc' = [pc EXCEPT ![s] = IF ExchangeRechecks THEN "issued" ELSE "done"]
    /\ UNCHANGED <<epoch, passed, lock, txRevoke, txIns, txIssue, seen, seenX, changes, commitEpoch>>

\* RecheckPasswordAfterSignIn, last hook of sign_in_with_token: as SignInRecheck,
\* compared with the hash the exchange's query read.
ExchangeRecheck(s) ==
    /\ pc[s] = "issued" /\ lock = "free"
    /\ IF epoch = seenX[s]
         THEN /\ jwt' = [jwt EXCEPT ![Exchanged(s)] = "user"]
              /\ pc' = [pc EXCEPT ![s] = "done"]
              /\ UNCHANGED row
         ELSE /\ row' = [row EXCEPT ![Exchanged(s)] = "revocation"]
              /\ pc' = [pc EXCEPT ![s] = "rejected"]
              /\ UNCHANGED jwt
    /\ UNCHANGED <<epoch, passed, basis, born, lock, txRevoke, txIns, txIssue, seen, seenX, changes, commitEpoch>>

AllFinished ==
    /\ \A p \in SignIns \cup Resets : pc[p] \in {"done", "rejected"}
    /\ pc[Owner] = "idle" /\ changes = MaxChanges
    /\ UNCHANGED vars

Next ==
    \/ ChangeUpdatesHash \/ ChangeRevokesAll \/ ChangeCommits
    \/ \E r \in Resets : \/ ResetValidatesLink(r) \/ ResetUpdatesHash(r)
                         \/ ResetIssuesSession(r) \/ ResetRevokesAll(r)
                         \/ ResetRevokesLink(r) \/ ResetCommits(r)
    \/ \E s \in SignIns : \/ PasswordChecked(s) \/ TokenStored(s) \/ SignInRecheck(s)
                          \/ ExchangeVerifies(s) \/ ExchangeReads(s) \/ ExchangeConsumes(s)
                          \/ ExchangeIssues(s) \/ ExchangeRecheck(s)
    \/ AllFinished

Spec == Init /\ [][Next]_vars

---------------------------------------------------------------------------
TypeOK ==
    /\ epoch \in Nat /\ passed \in Nat
    /\ row \in [Jtis -> Purposes] /\ jwt \in [Jtis -> Claims]
    /\ lock \in Procs \cup {"free"}
    /\ txRevoke \subseteq Jtis /\ txIns \subseteq Jtis /\ txIssue \subseteq Jtis

\* Every session token minted before the latest committed password
\* change reached its revoke-all is dead. (Sessions that existed before the change.)
StoredSessionsRevoked ==
    \A j \in Jtis : Live(j) => born[j] >= epoch

\* THE PROMISE. No live session rests on a password check older than the
\* committed password, including sign-ins that raced the change.
NoStaleSession ==
    \A j \in Jtis : Live(j) => basis[j] >= epoch

\* A completed reset hands its client a session (Password.Actions.reset returns
\* it as metadata; AuthController.success stores it). Right after the reset
\* commits, with no later password change, that session works.
ResetSessionUsable ==
    \A r \in Resets : (ResetIssuesToken /\ pc[r] = "done" /\ commitEpoch[r] = epoch)
                        => Live(ResetSession(r))

ResetLinkSingleUse ==
    Cardinality({r \in Resets : pc[r] = "done"}) <= 1
====
