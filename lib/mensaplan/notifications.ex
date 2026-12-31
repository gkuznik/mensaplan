defmodule Mensaplan.Notifications do
  @moduledoc """
  Context for managing user notification channels, dish alert rules,
  verification/unsubscribe tokens, and live dish pattern previews.
  """

  import Ecto.Query, warn: false

  alias Mensaplan.Accounts.User
  alias Mensaplan.Mailer
  alias Mensaplan.Mensa.Dish
  alias Mensaplan.Mensa.DishOffering
  alias Mensaplan.Notifications.Channel
  alias Mensaplan.Notifications.Matcher
  alias Mensaplan.Notifications.Renderer
  alias Mensaplan.Notifications.Rule
  alias Mensaplan.Notifications.WebhookClient
  alias Mensaplan.Repo

  @max_channels_per_user 5
  @max_rules_per_user 20
  @verify_token_salt "notification_channel_verify"
  @unsubscribe_token_salt "notification_rule_unsubscribe"
  @verify_token_max_age 86_400
  @unsubscribe_token_max_age 86_400 * 90
  @verification_cooldown_seconds 120

  def max_channels_per_user, do: @max_channels_per_user
  def max_rules_per_user, do: @max_rules_per_user

  # ---------------------------------------------------------------------------
  # Channels
  # ---------------------------------------------------------------------------

  def list_channels(user_id) do
    Repo.all(
      from c in Channel,
        where: c.user_id == ^user_id,
        order_by: [asc: c.inserted_at, asc: c.id]
    )
  end

  def get_user_channel(user_id, channel_id) do
    Repo.get_by(Channel, id: channel_id, user_id: user_id)
  end

  def get_user_channel!(user_id, channel_id) do
    Repo.get_by!(Channel, id: channel_id, user_id: user_id)
  end

  def change_channel(%Channel{} = channel, attrs \\ %{}) do
    Channel.changeset(channel, attrs)
  end

  @doc """
  Creates a notification channel for `user`.

  - Webhooks are validated against SSRF (DNS/IP check) and immediately active.
  - Email channels matching `user`'s verified Discord email are immediately verified.
  - Any other email address is created unverified and sent a signed verification link.
  """
  def create_channel(%User{} = user, attrs, opts \\ []) do
    locale = Keyword.get(opts, :locale, "en")

    if channel_count(user.id) >= @max_channels_per_user do
      {:error, :quota_exceeded}
    else
      changeset =
        %Channel{user_id: user.id}
        |> Channel.changeset(attrs)
        |> maybe_validate_webhook_ssrf(opts)
        |> prepare_channel_defaults(user)

      case Repo.insert(changeset) do
        {:ok, %Channel{kind: "email", verified_at: nil} = channel} ->
          case send_verification_email(channel, locale) do
            {:ok, updated} -> {:ok, updated}
            {:error, _reason} -> {:ok, channel}
          end

        {:ok, channel} ->
          {:ok, channel}

        {:error, changeset} ->
          {:error, changeset}
      end
    end
  end

  @doc """
  Auto-provisions a pre-verified email channel from a user's verified Discord
  email on login when the user does not yet have any notification channels.
  """
  def maybe_provision_discord_email_channel(%User{email: email, email_verified: true} = user)
      when is_binary(email) and email != "" do
    if channel_count(user.id) == 0 do
      add_discord_email_channel(user)
    else
      :noop
    end
  end

  def maybe_provision_discord_email_channel(_user), do: :noop

  @doc """
  Creates a pre-verified channel for the user's verified Discord email.
  """
  def add_discord_email_channel(%User{email: email, email_verified: true} = user)
      when is_binary(email) and email != "" do
    create_channel(user, %{
      "name" => "Discord Email",
      "kind" => "email",
      "target" => email
    })
  end

  def add_discord_email_channel(_user), do: {:error, :no_verified_discord_email}

  @doc """
  Returns `true` if `user` has a verified Discord email that is not yet configured
  as an email channel.
  """
  def can_import_discord_email?(%User{email: email, email_verified: true}, channels)
      when is_binary(email) and email != "" do
    normalized = String.downcase(email)
    not Enum.any?(channels, &(&1.kind == "email" and String.downcase(&1.target) == normalized))
  end

  def can_import_discord_email?(_user, _channels), do: false

  @doc """
  Sends (or resends) a verification email for an unverified email channel,
  enforcing a 2-minute cooldown between sends.
  """
  def send_verification_email(channel, locale \\ "en")

  def send_verification_email(%Channel{kind: "email", verified_at: nil} = channel, locale) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    in_cooldown? =
      case channel.verification_sent_at do
        %DateTime{} = sent_at ->
          DateTime.diff(now, sent_at, :second) < @verification_cooldown_seconds

        _ ->
          false
      end

    if in_cooldown? do
      {:error, :cooldown}
    else
      token = verification_token(channel)
      verify_url = MensaplanWeb.Endpoint.url() <> "/#{locale}/notifications/verify/#{token}"
      email = Renderer.build_verification_email(channel, verify_url, locale)

      case Mailer.deliver(email) do
        {:ok, _meta} ->
          channel
          |> Ecto.Changeset.change(verification_sent_at: now)
          |> Repo.update()

        {:error, reason} ->
          {:error, reason}
      end
    end
  end

  def send_verification_email(%Channel{verified_at: %DateTime{}}, _locale),
    do: {:error, :already_verified}

  def send_verification_email(_channel, _locale), do: {:error, :invalid_channel}

  @doc """
  Generates a signed 24-hour verification token for an email channel.
  """
  def verification_token(%Channel{id: id, target: target}) do
    Phoenix.Token.sign(MensaplanWeb.Endpoint, @verify_token_salt, {id, target})
  end

  @doc """
  Verifies an email channel using a signed verification token.
  """
  def verify_channel_by_token(token) when is_binary(token) do
    with {:ok, {channel_id, target}} <-
           Phoenix.Token.verify(MensaplanWeb.Endpoint, @verify_token_salt, token,
             max_age: @verify_token_max_age
           ),
         %Channel{kind: "email", target: ^target} = channel <- Repo.get(Channel, channel_id) do
      if Channel.verified?(channel) do
        {:ok, channel}
      else
        now = DateTime.utc_now() |> DateTime.truncate(:second)

        channel
        |> Ecto.Changeset.change(verified_at: now)
        |> Repo.update()
      end
    else
      _ -> {:error, :invalid_token}
    end
  end

  def verify_channel_by_token(_), do: {:error, :invalid_token}

  def reenable_channel(user_id, channel_id) do
    case get_user_channel(user_id, channel_id) do
      nil ->
        {:error, :not_found}

      channel ->
        channel
        |> Ecto.Changeset.change(
          consecutive_failures: 0,
          disabled_reason: nil,
          last_error_at: nil
        )
        |> Repo.update()
    end
  end

  def delete_channel(user_id, channel_id) do
    case get_user_channel(user_id, channel_id) do
      nil -> {:error, :not_found}
      channel -> Repo.delete(channel)
    end
  end

  @doc """
  Sends an immediate test notification through `channel_id`.
  """
  def send_test_notification(user_id, channel_id, locale \\ "en", opts \\ []) do
    case get_user_channel(user_id, channel_id) do
      nil ->
        {:error, :not_found}

      %Channel{kind: "email", verified_at: nil} ->
        {:error, :unverified}

      %Channel{kind: "email"} = channel ->
        email = Renderer.build_test_email(channel, locale)

        case Mailer.deliver(email) do
          {:ok, _} -> :ok
          {:error, reason} -> {:error, inspect(reason)}
        end

      %Channel{kind: "webhook"} = channel ->
        payload = Renderer.build_test_webhook_payload(channel.webhook_type, channel, locale)

        case WebhookClient.deliver(channel, payload, opts) do
          :ok -> :ok
          {:error, _kind, reason} -> {:error, reason}
        end
    end
  end

  # ---------------------------------------------------------------------------
  # Rules
  # ---------------------------------------------------------------------------

  def list_rules(user_id) do
    Repo.all(
      from r in Rule,
        where: r.user_id == ^user_id,
        preload: [:channel],
        order_by: [desc: r.inserted_at, desc: r.id]
    )
  end

  def get_user_rule(user_id, rule_id) do
    Repo.one(
      from r in Rule,
        where: r.id == ^rule_id and r.user_id == ^user_id,
        preload: [:channel]
    )
  end

  def change_rule(%Rule{} = rule, attrs \\ %{}) do
    Rule.changeset(rule, attrs)
  end

  def create_rule(%User{} = user, attrs) do
    if rule_count(user.id) >= @max_rules_per_user do
      {:error, :quota_exceeded}
    else
      %Rule{user_id: user.id}
      |> Rule.changeset(attrs)
      |> validate_channel_ownership(user.id)
      |> Repo.insert()
      |> case do
        {:ok, rule} -> {:ok, Repo.preload(rule, :channel)}
        error -> error
      end
    end
  end

  def update_rule(%User{} = user, %Rule{user_id: user_id} = rule, attrs)
      when user_id == user.id do
    rule
    |> Rule.changeset(attrs)
    |> validate_channel_ownership(user.id)
    |> Repo.update()
    |> case do
      {:ok, updated} -> {:ok, Repo.preload(updated, :channel, force: true)}
      error -> error
    end
  end

  def toggle_rule(user_id, rule_id) do
    case get_user_rule(user_id, rule_id) do
      nil ->
        {:error, :not_found}

      rule ->
        rule
        |> Ecto.Changeset.change(enabled: !rule.enabled)
        |> Repo.update()
    end
  end

  def delete_rule(user_id, rule_id) do
    case get_user_rule(user_id, rule_id) do
      nil -> {:error, :not_found}
      rule -> Repo.delete(rule)
    end
  end

  @doc """
  Generates a signed unsubscribe token to pause a rule without login (RFC 8058).
  """
  def unsubscribe_token(%Rule{id: rule_id}) do
    Phoenix.Token.sign(MensaplanWeb.Endpoint, @unsubscribe_token_salt, rule_id)
  end

  @doc """
  Disables a notification rule identified by a signed unsubscribe token.
  """
  def unsubscribe_rule_by_token(token) when is_binary(token) do
    with {:ok, rule_id} <-
           Phoenix.Token.verify(MensaplanWeb.Endpoint, @unsubscribe_token_salt, token,
             max_age: @unsubscribe_token_max_age
           ),
         %Rule{} = rule <- Repo.get(Rule, rule_id) do
      rule
      |> Ecto.Changeset.change(enabled: false)
      |> Repo.update()
    else
      _ -> {:error, :invalid_token}
    end
  end

  def unsubscribe_rule_by_token(_), do: {:error, :invalid_token}

  # ---------------------------------------------------------------------------
  # Live Dish Pattern Preview
  # ---------------------------------------------------------------------------

  @doc """
  Previews how many known dishes in the database match `pattern` (optionally
  scoped to `canteen_id`), returning `{:ok, %{count: integer, sample: [Dish.t()]}}`
  or `{:error, reason}`.
  """
  def preview_matching_dishes(pattern, canteen_id \\ nil, limit \\ 6) do
    with {:ok, compiled} <- Matcher.compile(pattern),
         {:ok, ilike_patterns} <- Matcher.to_ilike_patterns(pattern) do
      base_query =
        if canteen_id not in [nil, ""] do
          from d in Dish,
            join: o in DishOffering,
            on: o.dish_id == d.id and o.canteen == ^canteen_id
        else
          from(d in Dish)
        end

      ilike_filter =
        Enum.reduce(ilike_patterns, dynamic(false), fn pat, acc ->
          dynamic(
            [d],
            ^acc or ilike(d.normalized_name, ^pat) or ilike(d.name_de, ^pat) or
              ilike(d.name_en, ^pat)
          )
        end)

      candidates =
        base_query
        |> where(^ilike_filter)
        |> order_by([d], asc: d.name_de)
        |> limit(200)
        |> Repo.all()

      matched = Enum.filter(candidates, &Matcher.match_dish?(compiled, &1))

      {:ok, %{count: length(matched), sample: Enum.take(matched, limit)}}
    end
  end

  # ---------------------------------------------------------------------------
  # Private helpers
  # ---------------------------------------------------------------------------

  defp channel_count(user_id) do
    Repo.aggregate(from(c in Channel, where: c.user_id == ^user_id), :count)
  end

  defp rule_count(user_id) do
    Repo.aggregate(from(r in Rule, where: r.user_id == ^user_id), :count)
  end

  defp maybe_validate_webhook_ssrf(%Ecto.Changeset{valid?: true} = changeset, opts) do
    if Ecto.Changeset.get_field(changeset, :kind) == "webhook" do
      target = Ecto.Changeset.get_field(changeset, :target)

      case WebhookClient.validate_url(target, opts) do
        {:ok, _} -> changeset
        {:error, reason} -> Ecto.Changeset.add_error(changeset, :target, reason)
      end
    else
      changeset
    end
  end

  defp maybe_validate_webhook_ssrf(changeset, _opts), do: changeset

  defp prepare_channel_defaults(%Ecto.Changeset{valid?: true} = changeset, user) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    case Ecto.Changeset.get_field(changeset, :kind) do
      "webhook" ->
        changeset = Ecto.Changeset.put_change(changeset, :verified_at, now)

        if Ecto.Changeset.get_field(changeset, :webhook_type) == "json" do
          secret = :crypto.strong_rand_bytes(32) |> Base.encode16(case: :lower)
          Ecto.Changeset.put_change(changeset, :webhook_secret, secret)
        else
          Ecto.Changeset.put_change(changeset, :webhook_secret, nil)
        end

      "email" ->
        target = Ecto.Changeset.get_field(changeset, :target)

        if user.email_verified and is_binary(user.email) and
             String.downcase(user.email) == String.downcase(target) do
          Ecto.Changeset.put_change(changeset, :verified_at, now)
        else
          changeset
        end

      _ ->
        changeset
    end
  end

  defp prepare_channel_defaults(changeset, _user), do: changeset

  defp validate_channel_ownership(%Ecto.Changeset{valid?: true} = changeset, user_id) do
    channel_id = Ecto.Changeset.get_field(changeset, :channel_id)

    if Repo.exists?(from c in Channel, where: c.id == ^channel_id and c.user_id == ^user_id) do
      changeset
    else
      Ecto.Changeset.add_error(changeset, :channel_id, "is invalid")
    end
  end

  defp validate_channel_ownership(changeset, _user_id), do: changeset
end
