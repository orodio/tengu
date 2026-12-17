defmodule Tengu.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      TenguWeb.Telemetry,
      Tengu.Repo,
      {Oban,
       AshOban.config(
         Application.fetch_env!(:tengu, :ash_domains),
         Application.fetch_env!(:tengu, Oban)
       )},
      # Start a worker by calling: Tengu.Worker.start_link(arg)
      # {Tengu.Worker, arg},
      # Start to serve requests, typically the last entry
      {DNSCluster, query: Application.get_env(:tengu, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: Tengu.PubSub},
      TenguWeb.Endpoint,
      {Absinthe.Subscription, TenguWeb.Endpoint},
      AshGraphql.Subscription.Batcher,
      {AshAuthentication.Supervisor, [otp_app: :tengu]}
    ]

    # See https://elixir.hexdocs.pm/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: Tengu.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    TenguWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
