defmodule TenguWeb.LiveUserAuthLawsTest do
  use ExUnit.Case, async: true
  use Lynx.Case

  alias Phoenix.LiveView.Socket
  alias TenguWeb.LiveUserAuth

  laws "TenguWeb.LiveUserAuth" do
    cutoff(&AshAuthentication.Phoenix.LiveSession.assign_new_resources/2)
    cutoff(&Phoenix.VerifiedRoutes.unverified_path/4)
    cutoff(&Kernel.inspect/1)
    cutoff(&ArgumentError.exception/1)
    cutoff(&Protocol.UndefinedError.exception/1)
    cutoff(&Exception.normalize/3)
    cutoff(String.Unicode)
    cutoff_impls(String.Chars, except: [BitString, Atom, Integer])
    cutoff_impls(Enumerable, except: [List, Map])

    law(optional_always_assigns_current_user(socket, params, session),
      requires: socket?(socket),
      ensures:
        optional_ok?(socket, LiveUserAuth.on_mount(:live_user_optional, params, session, socket)),
      proof: ~LEAN"""
      refine ⟨0, fun depth _ => ?_⟩
      simp only [«optional_always_assigns_current_user:requires/3», «socket?/1»] at requires
      split at requires <;> try simp at requires
      rename_i assigns hsock
      split at requires <;> try simp at requires
      rename_i changed hch
      obtain ⟨hmap, hns⟩ := requires
      obtain ⟨entries, rfl, -, hs⟩ := Lynx.Term.getMapKeys_eq_cons hsock
      obtain ⟨aentries, rfl, -, ha⟩ := Lynx.Term.getMapKeys_eq_cons hch
      cases changed <;> simp at hmap
      simp at hs ha
      have hget : ∀ d, Elixir.Access.«get/2» d (.map aentries) (.atom "current_user") =
          .ok ((Lynx.Term.mapLookup aentries (.atom "current_user")).getD (.atom "nil")) := by
        intro d
        rcases hst : Lynx.Term.mapLookup aentries (.atom "__struct__") with _ | v
        all_goals try cases v
        all_goals cases hcu : Lynx.Term.mapLookup aentries (.atom "current_user") <;>
          simp [Elixir.Access.«get/2», Elixir.Access.«get/3», Lynx.Term.getMapKeys_map, hst, hcu] at hns ⊢
      rename_i centries
      rcases hcu : Lynx.Term.mapLookup aentries (.atom "current_user") with _ | v
      all_goals try obtain rfl | h1 := Classical.em (v = .atom "false")
      all_goals try obtain rfl | h2 := Classical.em (v = .atom "nil")
      all_goals cases hcc : Lynx.Term.mapLookup centries (.atom "current_user") <;>
        simp [*, «optional_always_assigns_current_user:ensures/3»,
          Elixir.TenguWeb.LiveUserAuth.«on_mount/4», «optional_ok?/2», Lynx.Term.getMapKeys_map,
          Elixir.Phoenix.Component.«assign/3»,
          Elixir.Phoenix.Component.«validate_assign_key!/1», Elixir.Phoenix.LiveView.Utils.«assign/3»,
          Elixir.Phoenix.LiveView.Utils.«force_assign/3», Elixir.Phoenix.LiveView.Utils.«force_assign/4»,
          Elixir.Map.«get/2», Elixir.Map.«get/3», Elixir.Map.«put_new/3», Erlang.maps.«put/3»,
          Erlang.maps.«update/3», Erlang.erlang.«=:=/2»]
      """
    )
  end

  defp socket?(%Socket{assigns: %{__changed__: changed} = assigns}),
    do: is_map(changed) and not is_struct(assigns)

  defp socket?(_), do: false

  defp optional_ok?(socket, {:cont, %Socket{assigns: %{current_user: user}}}),
    do: user == if(socket.assigns[:current_user], do: socket.assigns[:current_user], else: nil)

  defp optional_ok?(_socket, _result), do: false
end
