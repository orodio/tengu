# Replays each TLC counterexample of PasswordChangeLogout.tla against the real
# code, one model step per code step. A request is paused at the step boundary
# the model names by blocking inside Ash's own telemetry span
# ([:ash, :accounts, :create | :action, :start]), which fires before the action
# opens its transaction.
defmodule Tengu.VerifyPasswordChangeLogout.ReplayTest do
  use Tengu.DataCase, async: false

  import Tengu.AccountsFixtures
  import Tengu.AshPause

  alias AshAuthentication.Strategy

  test "control: a session that existed before change_password is revoked (StoredSessionsRevoked)" do
    user = register!()
    {:ok, signed_in} = sign_in(user, old_password())
    assert authenticates?(signed_in.__metadata__.token)

    assert {:ok, _} = change_password(user)
    refute authenticates?(signed_in.__metadata__.token)
  end

  test "finding ResetLinkSingleUse: two concurrent submits of one reset link both change the password" do
    user = register!()
    {:ok, reset_token} = Strategy.Password.reset_token_for(password_strategy(), user)

    # ResetValidatesLink(r1): r1 has verified the link and pauses before its update.
    # reset_password_with_token is upgraded to an atomic update, which Ash runs
    # through Ash.Actions.Update.Bulk under an :action span.
    pid = run_paused(fn -> reset(reset_token) end, {:action, :start, :reset_password_with_token})

    # r2 runs to commit: ResetValidatesLink .. ResetCommits.
    assert {:ok, _} = reset(reset_token)
    assert {:error, _} = reset(reset_token)

    assert {:ok, _} = resume(pid)
  end
end
