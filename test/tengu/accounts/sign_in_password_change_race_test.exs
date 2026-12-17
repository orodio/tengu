defmodule Tengu.Accounts.SignInPasswordChangeRaceTest do
  # Needs real, separate database connections: the sign-in must wait on a row
  # lock that another connection's open transaction holds, which the shared
  # SQL sandbox cannot show.
  use ExUnit.Case, async: false

  import Ecto.Query
  import Tengu.AccountsFixtures
  import Tengu.AshPause

  alias Tengu.Repo

  setup do
    Ecto.Adapters.SQL.Sandbox.mode(Repo, :auto)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.mode(Repo, :manual) end)
    :ok
  end

  test "a sign-in waits for an uncommitted password change, then fails" do
    user = register!()
    on_exit(fn -> delete_user!(user) end)

    change =
      run_paused(fn -> change_password(user) end, {:action, :stop, :log_out_everywhere})

    test = self()
    spawn_link(fn -> send(test, {:signed_in, sign_in(user, old_password())}) end)

    refute_receive {:signed_in, _}, 500

    assert {:ok, _} = resume(change)
    assert_receive {:signed_in, {:error, _}}, 5_000

    subject = AshAuthentication.user_to_subject(user)
    refute Repo.exists?(from t in "tokens", where: t.subject == ^subject and t.purpose == "user")
    assert {:ok, _} = sign_in(user, new_password())
  end

  defp delete_user!(user) do
    Ecto.Adapters.SQL.Sandbox.mode(Repo, :auto)
    subject = AshAuthentication.user_to_subject(user)
    Repo.delete_all(from t in "tokens", where: t.subject == ^subject)
    Repo.delete_all(from u in "users", where: u.id == type(^user.id, :binary_id))
  end
end
