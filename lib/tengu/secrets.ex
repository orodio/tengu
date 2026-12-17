defmodule Tengu.Secrets do
  use AshAuthentication.Secret

  def secret_for(
        [:authentication, :tokens, :signing_secret],
        Tengu.Accounts.User,
        _opts,
        _context
      ) do
    Application.fetch_env(:tengu, :token_signing_secret)
  end
end
