defmodule Tengu.Accounts.PasswordChangeLogoutTest do
  use Tengu.DataCase, async: false

  import Tengu.AccountsFixtures
  import Tengu.AshPause

  alias AshAuthentication.Strategy

  test "a session from before a password change no longer authenticates" do
    user = register!()
    {:ok, signed_in} = sign_in(user, old_password())
    assert authenticates?(signed_in.__metadata__.token)

    assert {:ok, _} = change_password(user)
    refute authenticates?(signed_in.__metadata__.token)
  end

  test "a sign-in that checked the old password fails once the change commits" do
    user = register!()

    pid = run_paused(fn -> sign_in(user, old_password()) end, {:create, :start, :store_token})

    assert {:ok, _} = change_password(user)

    assert {:error, _} = resume(pid)
    refute live_user_token?(user)
  end

  test "a LiveView sign-in that checked the old password fails once the change commits" do
    user = register!()

    pid =
      run_paused(fn -> sign_in_for_exchange(user) end, {:create, :start, :store_token})

    assert {:ok, _} = change_password(user)

    assert {:error, _} = resume(pid)
    assert live_tokens(user) == []
  end

  for {step, pause} <- [
        {"after verifying the token", {:action, :stop, :revoked?}},
        {"before storing the session", {:create, :start, :store_token}}
      ] do
    test "a sign-in token exchange paused #{step} fails once the change commits" do
      user = register!()
      {:ok, signed_in} = sign_in_for_exchange(user)
      token = signed_in.__metadata__.token

      pid = run_paused(fn -> exchange(token) end, unquote(Macro.escape(pause)))
      assert {:ok, _} = change_password(user)

      assert {:error, _} = resume(pid)
      assert live_tokens(user) == []
    end
  end

  test "a password reset signs the user in and logs out older sessions" do
    user = register!()
    {:ok, before} = sign_in(user, old_password())
    {:ok, reset_token} = Strategy.Password.reset_token_for(password_strategy(), user)

    assert {:ok, reset_user} = reset(reset_token)

    assert authenticates?(reset_user.__metadata__.token)
    refute authenticates?(before.__metadata__.token)
    assert {:error, _} = sign_in(user, old_password())
    assert {:ok, _} = sign_in(user, new_password())
  end

  defp sign_in_for_exchange(user) do
    Strategy.action(
      password_strategy(),
      :sign_in,
      %{"email" => to_string(user.email), "password" => old_password()},
      context: %{token_type: :sign_in}
    )
  end

  defp exchange(token) do
    Strategy.action(password_strategy(), :sign_in_with_token, %{"token" => token})
  end

  defp live_tokens(user) do
    subject = AshAuthentication.user_to_subject(user)

    Repo.all(
      from t in "tokens",
        where: t.subject == ^subject and t.purpose in ["user", "sign_in"],
        select: t.purpose
    )
  end

  defp live_user_token?(user) do
    subject = AshAuthentication.user_to_subject(user)

    Repo.exists?(from t in "tokens", where: t.subject == ^subject and t.purpose == "user")
  end
end
