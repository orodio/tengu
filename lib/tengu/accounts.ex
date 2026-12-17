defmodule Tengu.Accounts do
  use Ash.Domain,
    otp_app: :tengu

  resources do
    resource Tengu.Accounts.Token
    resource Tengu.Accounts.User
    resource Tengu.Accounts.ApiKey
  end
end
