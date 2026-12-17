defmodule Tengu.AccountsFixtures do
  alias AshAuthentication.{Info, Strategy}
  alias AshAuthentication.Plug.Helpers
  alias Tengu.Accounts.User

  @old "old-password-1"
  @new "new-password-2"
  def old_password, do: @old
  def new_password, do: @new

  def password_strategy, do: Info.strategy!(User, :password)

  def register! do
    {:ok, user} =
      Strategy.action(password_strategy(), :register, %{
        "email" => "user-#{System.unique_integer([:positive])}@example.com",
        "password" => @old,
        "password_confirmation" => @old
      })

    user
  end

  def sign_in(user, password) do
    Strategy.action(password_strategy(), :sign_in, %{
      "email" => to_string(user.email),
      "password" => password
    })
  end

  def change_password(user) do
    user
    |> Ash.Changeset.for_update(
      :change_password,
      %{current_password: @old, password: @new, password_confirmation: @new},
      authorize?: false
    )
    |> Ash.update(authorize?: false)
  end

  def reset(reset_token) do
    Strategy.action(password_strategy(), :reset, %{
      "reset_token" => reset_token,
      "password" => @new,
      "password_confirmation" => @new
    })
  end

  def authenticates?(token) do
    match?(
      {:ok, _},
      Helpers.authenticate_resource_from_session(User, %{"user_token" => token}, :tengu, [])
    )
  end
end
