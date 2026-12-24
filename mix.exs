defmodule LingoFuseElixirAgent.MixProject do
  use Mix.Project

  @version "0.1.0"

  def project do
    [
      app: :lingofuse_elixir_agent,
      version: @version,
      elixir: "~> 1.15",
      start_permanent: Mix.env() == :prod,
      deps: [],
      description: "Official Elixir client for the Z-AgentHub LingoFuse JSON protocol",
      escript: escript(),
      docs: [main: "ZAgentHub"]
    ]
  end

  def application do
    [
      extra_applications: [:logger],
      mod: {LingoFuse.Application, []}
    ]
  end

  defp escript do
    [
      main_module: ZAgentHub.Probe,
      name: "z_agenthub_probe"
    ]
  end
end