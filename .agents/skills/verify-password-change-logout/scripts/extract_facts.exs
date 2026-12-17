# Reads the compiled authentication config of Tengu.Accounts.User and
# Tengu.Accounts.Token and prints a TLA+ module, CodeFacts, that the model
# PasswordChangeLogout.tla EXTENDS.
#
# Run from the repo root (check.sh does this):
#   MIX_ENV=test mix run --no-start .claude/skills/verify-password-change-logout/scripts/extract_facts.exs OUT.tla

alias Tengu.Accounts.{Token, User}

[out] = System.argv()

change_mods = fn changes ->
  changes
  |> Enum.flat_map(fn
    %{change: {mod, _opts}} -> [mod]
    _validation -> []
  end)
end

action_changes = fn resource, name ->
  case Ash.Resource.Info.action(resource, name) do
    nil -> []
    action -> change_mods.(action.changes)
  end
end

log_out_everywhere =
  User
  |> AshAuthentication.Info.authentication_add_ons()
  |> Enum.find(&is_struct(&1, AshAuthentication.AddOn.LogOutEverywhere))

on_password_change = AshAuthentication.AddOn.LogOutEverywhere.OnPasswordChange
{:ok, password} = AshAuthentication.Info.strategy(User, :password)

# Ash runs an action's own changes, then every global `changes` entry on
# update whose `where` admits the action, and the after_action hooks those add
# run in that same order.
global_excludes? = fn change, action ->
  Enum.any?(change.where || [], fn
    {Ash.Resource.Validation.Negate, opts} ->
      case opts[:validation] do
        {Ash.Resource.Validation.ActionIs, inner} ->
          action in List.wrap(inner[:action])

        other ->
          raise "extract_facts: unmodeled negate(#{inspect(other)}) on #{inspect(change.change)}"
      end

    other ->
      raise "extract_facts: unmodeled where #{inspect(other)} on #{inspect(change.change)}"
  end)
end

run_order = fn action ->
  own =
    case Ash.Resource.Info.action(User, action) do
      nil -> []
      act -> for %{change: {mod, opts}} <- act.changes, do: {mod, opts}
    end

  global =
    for %{change: {mod, opts}} = change <- Ash.Resource.Info.changes(User, :update),
        not (mod == on_password_change and global_excludes?.(change, action)),
        do: {mod, opts}

  own ++ global
end

# A log-out that fires on a password change: it watches the strategy's hash
# field, or has no field and so fires on every update it is attached to.
password_logout? = fn
  {^on_password_change, opts} ->
    Keyword.get(opts, :hashed_password_field, password.hashed_password_field) ==
      password.hashed_password_field

  _ ->
    false
end

on_password_change_hooked? = fn action ->
  log_out_everywhere != nil and Enum.any?(run_order.(action), password_logout?)
end

reset_order = run_order.(:reset_password_with_token)
any_logout? = fn change -> match?({^on_password_change, _}, change) end

issue_at =
  Enum.find_index(reset_order, &match?({AshAuthentication.GenerateTokenChange, _}, &1))

reset_revoke_before_issue? =
  is_integer(issue_at) and
    reset_order |> Enum.take(issue_at) |> Enum.any?(password_logout?) and
    not (reset_order
         |> Enum.drop(issue_at + 1)
         |> Enum.any?(any_logout?))

rechecks_last? = fn action ->
  case Ash.Resource.Info.action(User, action) do
    nil ->
      false

    act ->
      match?(
        %{preparation: {Tengu.Accounts.User.Preparations.RecheckPasswordAfterSignIn, _}},
        List.last(act.preparations)
      ) and Ash.Resource.Info.preparations(User) == []
  end
end

revoke_all_wired? =
  case AshAuthentication.TokenResource.Info.token_revocation_revoke_all_stored_for_subject_action_name(
         Token
       ) do
    {:ok, name} ->
      AshAuthentication.TokenResource.RevokeAllStoredForSubjectChange in action_changes.(
        Token,
        name
      )

    _ ->
      false
  end

hash = AshAuthentication.Strategy.Password.HashPasswordChange

change_password_changes_hash? = hash in action_changes.(User, :change_password)
reset_changes_hash? = hash in action_changes.(User, :reset_password_with_token)

reset_issues_token? =
  AshAuthentication.GenerateTokenChange in action_changes.(User, :reset_password_with_token)

include =
  case log_out_everywhere && log_out_everywhere.include_purposes do
    nil -> nil
    list -> list
  end

exclude = (log_out_everywhere && log_out_everywhere.exclude_purposes) || []

tla_bool = fn
  true -> "TRUE"
  _ -> "FALSE"
end

tla_set = fn list -> "{" <> Enum.map_join(list, ", ", &~s("#{&1}")) <> "}" end

facts = [
  {"ChangePasswordRevokes",
   "\\* change_password changes the hash, OnPasswordChange runs for it, and revoke_all_stored_for_subject is wired",
   tla_bool.(
     on_password_change_hooked?.(:change_password) and revoke_all_wired? and
       change_password_changes_hash?
   )},
  {"ResetRevokes", "\\* the same, for reset_password_with_token",
   tla_bool.(
     on_password_change_hooked?.(:reset_password_with_token) and revoke_all_wired? and
       reset_changes_hash?
   )},
  {"ResetRevokeBeforeIssue",
   "\\* reset_password_with_token lists OnPasswordChange before GenerateTokenChange",
   tla_bool.(reset_revoke_before_issue?)},
  {"SignInRechecks",
   "\\* sign_in_with_password ends with RecheckPasswordAfterSignIn (no global preparations)",
   tla_bool.(rechecks_last?.(:sign_in_with_password))},
  {"ExchangeRechecks", "\\* sign_in_with_token ends with RecheckPasswordAfterSignIn",
   tla_bool.(rechecks_last?.(:sign_in_with_token))},
  {"ExcludedPurposes", "\\* log_out_everywhere exclude_purposes", tla_set.(exclude)},
  {"IncludeAllPurposes", "\\* log_out_everywhere include_purposes is unset",
   tla_bool.(include == nil)},
  {"IncludedPurposes", "\\* log_out_everywhere include_purposes", tla_set.(include || [])},
  {"StoreAllTokens", "\\* tokens.store_all_tokens?",
   tla_bool.(AshAuthentication.Info.authentication_tokens_store_all_tokens?(User))},
  {"RequireTokenPresence", "\\* tokens.require_token_presence_for_authentication?",
   tla_bool.(
     AshAuthentication.Info.authentication_tokens_require_token_presence_for_authentication?(User)
   )},
  {"ResetIssuesToken", "\\* reset_password_with_token has GenerateTokenChange",
   tla_bool.(reset_issues_token?)},
  {"SignInTokensEnabled", "\\* password strategy sign_in_tokens_enabled?",
   tla_bool.(password.sign_in_tokens_enabled?)}
]

body =
  Enum.map_join(facts, "\n", fn {name, comment, value} ->
    "#{comment}\n#{name} == #{value}"
  end)

File.write!(out, """
---- MODULE CodeFacts ----
\\* Generated by extract_facts.exs from the compiled Tengu.Accounts.User. Do not edit.
#{body}
====
""")

IO.puts(body)
