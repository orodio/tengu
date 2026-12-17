defmodule Tengu.Accounts.User.Preparations.RecheckPasswordAfterSignIn do
  @moduledoc """
  Stops a sign-in that races a password change from outliving it.

  The password strategy reads the user, checks the password, and only then
  stores the new token in a separate insert. A `change_password` or
  `reset_password_with_token` that commits in between has already run its
  log-out-everywhere revoke-all, which could not see the token, so the token
  would stay valid although the password it was issued for no longer works.

  Once the token is stored, this re-reads the user's password hash with
  `FOR SHARE`, which waits for an in-flight password change to commit. If the
  hash differs from the one the sign-in read, the token is revoked and the
  sign-in fails. If it is the same, no change has reached its revoke-all yet,
  so any later change will see and revoke the stored token.
  """
  use Ash.Resource.Preparation

  require Ash.Query

  alias AshAuthentication.{Errors.AuthenticationFailed, Info, TokenResource}

  @impl true
  def prepare(query, _opts, context) do
    Ash.Query.after_action(query, fn
      query, [user] -> recheck(query, user, context)
      _query, results -> {:ok, results}
    end)
  end

  defp recheck(query, user, context) do
    with token when is_binary(token) <- user.__metadata__[:token],
         false <- current_hashed_password(user) == user.hashed_password do
      revoke!(user, token, context)

      {:error,
       AuthenticationFailed.exception(
         strategy: strategy(query, context),
         query: query,
         caused_by: %{
           module: __MODULE__,
           action: query.action,
           resource: query.resource,
           message: "The password changed while signing in"
         }
       )}
    else
      _ -> {:ok, [user]}
    end
  end

  defp current_hashed_password(user) do
    user.__struct__
    |> Ash.Query.filter(id == ^user.id)
    |> Ash.Query.select([:hashed_password])
    |> Ash.Query.lock("FOR SHARE")
    |> Ash.read_one!(authorize?: false)
    |> case do
      nil -> nil
      current -> current.hashed_password
    end
  end

  defp revoke!(user, token, context) do
    :ok =
      user.__struct__
      |> Info.authentication_tokens_token_resource!()
      |> TokenResource.revoke(token, Ash.Context.to_opts(context))
  end

  defp strategy(query, context) do
    case Info.find_strategy(query, context, []) do
      {:ok, strategy} -> strategy
      :error -> nil
    end
  end
end
