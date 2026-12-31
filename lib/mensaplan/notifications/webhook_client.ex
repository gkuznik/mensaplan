defmodule Mensaplan.Notifications.WebhookClient do
  @moduledoc """
  Webhook type auto-detection, SSRF-protected URL validation, HMAC signing,
  and HTTP delivery via `Req`.
  """

  import Bitwise

  alias Mensaplan.Notifications.Channel

  @webhook_types ~w(mattermost discord slack teams ntfy json)
  @connect_timeout 5_000
  @receive_timeout 5_000
  @blocked_host_suffixes [".local", ".localhost", ".internal", ".home.arpa"]

  def webhook_types, do: @webhook_types

  @doc """
  Returns human-readable display label for each webhook type.
  """
  def type_label("mattermost"), do: "Mattermost"
  def type_label("discord"), do: "Discord"
  def type_label("slack"), do: "Slack"
  def type_label("teams"), do: "Microsoft Teams"
  def type_label("ntfy"), do: "ntfy"
  def type_label("json"), do: "Generic JSON"
  def type_label(other), do: to_string(other)

  @doc """
  Select options for the webhook type dropdown.
  """
  def type_options do
    Enum.map(@webhook_types, &{type_label(&1), &1})
  end

  @doc """
  Detects the most likely webhook format from a URL.
  Falls back to `"json"` when no known provider matches.
  """
  @spec detect_type(String.t() | nil) :: String.t()
  def detect_type(url) when is_binary(url) do
    lower = url |> String.trim() |> String.downcase()
    uri = URI.parse(lower)
    host = uri.host || ""
    path = uri.path || ""

    cond do
      host in ["discord.com", "discordapp.com", "ptb.discord.com", "canary.discord.com"] and
          String.starts_with?(path, "/api/webhooks/") ->
        "discord"

      host == "hooks.slack.com" or String.ends_with?(host, ".hooks.slack.com") ->
        "slack"

      String.contains?(host, "mattermost") or String.contains?(path, "mattermost") ->
        "mattermost"

      String.ends_with?(host, ".webhook.office.com") or
        String.ends_with?(host, ".logic.azure.com") or
        String.contains?(host, "powerplatform.com") or
          String.contains?(host, "teams") ->
        "teams"

      host == "ntfy.sh" or String.starts_with?(host, "ntfy.") ->
        "ntfy"

      true ->
        "json"
    end
  end

  def detect_type(_), do: "json"

  @doc """
  Fast syntactic validation of a webhook URL (no DNS lookup).
  Used inside Ecto changesets for responsive form validation.
  """
  @spec validate_url_syntax(String.t(), keyword()) :: :ok | {:error, String.t()}
  def validate_url_syntax(url, opts \\ []) when is_binary(url) do
    allow_http? = Keyword.get(opts, :allow_http, allow_http_default?())
    uri = URI.parse(String.trim(url))

    cond do
      uri.scheme not in allowed_schemes(allow_http?) ->
        if allow_http?,
          do: {:error, "must start with https:// or http://"},
          else: {:error, "must use https://"}

      uri.userinfo not in [nil, ""] ->
        {:error, "must not contain credentials"}

      uri.host in [nil, ""] ->
        {:error, "must include a valid host"}

      blocked_hostname?(uri.host) ->
        {:error, "private or local hosts are not allowed"}

      true ->
        :ok
    end
  end

  @doc """
  Full SSRF-safe validation: checks URL syntax, resolves DNS, and verifies
  that every resolved IPv4/IPv6 address is globally routable public.
  Returns `{:ok, %{uri: uri, ip: ip_tuple, host: host}}`.
  """
  @spec validate_url(String.t(), keyword()) :: {:ok, map()} | {:error, String.t()}
  def validate_url(url, opts \\ []) when is_binary(url) do
    with :ok <- validate_url_syntax(url, opts) do
      uri = URI.parse(String.trim(url))
      host = uri.host
      resolver = Keyword.get(opts, :dns_resolver, &resolve_host/1)

      case resolve_and_check_ips(host, resolver) do
        {:ok, [ip | _]} -> {:ok, %{uri: uri, ip: ip, host: host}}
        {:error, reason} -> {:error, reason}
      end
    end
  end

  @doc """
  Returns `true` if the given Erlang IPv4 or IPv6 tuple is a publicly routable
  unicast address (rejects loopback, private RFC1918, link-local, CGNAT, ULA,
  multicast, reserved, and IPv4-mapped IPv6 addresses pointing to private ranges).
  """
  @spec public_ip?(:inet.ip_address()) :: boolean()
  def public_ip?({a, b, c, d})
      when a in 0..255 and b in 0..255 and c in 0..255 and d in 0..255 do
    not (a == 0 or
           a == 10 or
           a == 127 or
           (a == 100 and b in 64..127) or
           (a == 169 and b == 254) or
           (a == 172 and b in 16..31) or
           (a == 192 and b == 0 and c == 0) or
           (a == 192 and b == 0 and c == 2) or
           (a == 192 and b == 168) or
           (a == 198 and b in 18..19) or
           (a == 198 and b == 51 and c == 100) or
           (a == 203 and b == 0 and c == 113) or
           a >= 224)
  end

  def public_ip?({0, 0, 0, 0, 0, 0xFFFF, g, h}) do
    public_ip?({g >>> 8, g &&& 0xFF, h >>> 8, h &&& 0xFF})
  end

  def public_ip?({0, 0, 0, 0, 0, 0, 0, 0}), do: false
  def public_ip?({0, 0, 0, 0, 0, 0, 0, 1}), do: false

  def public_ip?({a, b, _c, _d, _e, _f, _g, _h}) do
    not (band(a, 0xFE00) == 0xFC00 or
           band(a, 0xFFC0) == 0xFE80 or
           band(a, 0xFF00) == 0xFF00 or
           (a == 0x2001 and b == 0x0DB8) or
           a == 0x0100)
  end

  def public_ip?(_), do: false

  @doc """
  Computes the `X-Mensaplan-Signature` HMAC-SHA256 header value for JSON payloads.
  """
  @spec sign_payload(String.t(), binary()) :: String.t()
  def sign_payload(secret, body) when is_binary(secret) and is_binary(body) do
    mac = :crypto.mac(:hmac, :sha256, secret, body) |> Base.encode16(case: :lower)
    "sha256=" <> mac
  end

  @doc """
  Delivers a rendered payload spec (`{:json, map}` or `{:text, body, headers}`)
  to a webhook channel with SSRF protection, IP pinning, and optional HMAC signing.

  Returns `:ok`, `{:error, :transient, reason}`, or `{:error, :permanent, reason}`.
  """
  @spec deliver(Channel.t(), tuple(), keyword()) ::
          :ok | {:error, :transient | :permanent, String.t()}
  def deliver(%Channel{kind: "webhook"} = channel, payload_spec, opts \\ []) do
    case validate_url(channel.target, opts) do
      {:error, reason} ->
        {:error, :permanent, "blocked webhook URL: #{reason}"}

      {:ok, %{uri: uri, ip: ip, host: host}} ->
        {body, headers} = build_request_body_and_headers(channel, payload_spec, uri)
        pinned_url = pin_uri_to_ip(uri, ip)
        http_post = Keyword.get(opts, :http_post, &default_http_post/4)

        case http_post.(pinned_url, body, headers, host) do
          {:ok, %{status: status}} when status in 200..299 ->
            :ok

          {:ok, %{status: status}} when status == 429 or status >= 500 ->
            {:error, :transient, "webhook returned HTTP #{status}"}

          {:ok, %{status: status}} ->
            {:error, :permanent, "webhook returned HTTP #{status}"}

          {:error, reason} ->
            {:error, :transient, "webhook request failed: #{inspect(reason)}"}
        end
    end
  end

  defp build_request_body_and_headers(channel, {:json, payload}, uri) do
    body = Jason.encode!(payload)

    headers =
      [
        {"host", host_header(uri)},
        {"content-type", "application/json"},
        {"user-agent", "Mensaplan-Notifications/1.0"}
      ]
      |> maybe_add_signature(channel, body)

    {body, headers}
  end

  defp build_request_body_and_headers(_channel, {:text, body, extra_headers}, uri) do
    headers =
      [
        {"host", host_header(uri)},
        {"content-type", "text/plain; charset=utf-8"},
        {"user-agent", "Mensaplan-Notifications/1.0"}
      ] ++ extra_headers

    {body, headers}
  end

  defp maybe_add_signature(headers, %Channel{webhook_type: "json", webhook_secret: secret}, body)
       when is_binary(secret) and secret != "" do
    headers ++ [{"x-mensaplan-signature", sign_payload(secret, body)}]
  end

  defp maybe_add_signature(headers, _channel, _body), do: headers

  defp default_http_post(pinned_url, body, headers, original_host) do
    Req.post(pinned_url,
      body: body,
      headers: headers,
      redirect: false,
      retry: false,
      receive_timeout: @receive_timeout,
      connect_options: [
        timeout: @connect_timeout,
        hostname: original_host
      ]
    )
  end

  defp pin_uri_to_ip(%URI{} = uri, ip) do
    ip_str = ip |> :inet.ntoa() |> List.to_string()
    formatted_host = if tuple_size(ip) == 8, do: "[#{ip_str}]", else: ip_str
    URI.to_string(%{uri | host: formatted_host})
  end

  defp host_header(%URI{scheme: "https", host: host, port: port}) when port in [nil, 443],
    do: host

  defp host_header(%URI{scheme: "http", host: host, port: port}) when port in [nil, 80], do: host
  defp host_header(%URI{host: host, port: port}), do: "#{host}:#{port}"

  defp resolve_and_check_ips(host, resolver) do
    case :inet.parse_address(String.to_charlist(host)) do
      {:ok, ip} ->
        if public_ip?(ip),
          do: {:ok, [ip]},
          else: {:error, "private or reserved IP addresses are not allowed"}

      {:error, _} ->
        case resolver.(host) do
          {:ok, []} ->
            {:error, "host could not be resolved"}

          {:ok, ips} ->
            if Enum.all?(ips, &public_ip?/1) do
              {:ok, ips}
            else
              {:error, "host resolves to a private or reserved IP address"}
            end

          {:error, _} ->
            {:error, "host could not be resolved"}
        end
    end
  end

  defp resolve_host(host) do
    charlist = String.to_charlist(host)

    v4 =
      case :inet.getaddrs(charlist, :inet) do
        {:ok, addrs} -> addrs
        _ -> []
      end

    v6 =
      case :inet.getaddrs(charlist, :inet6) do
        {:ok, addrs} -> addrs
        _ -> []
      end

    case v4 ++ v6 do
      [] -> {:error, :nxdomain}
      addrs -> {:ok, addrs}
    end
  end

  defp blocked_hostname?(host) do
    lower = String.downcase(host)

    lower in ["localhost", "ip6-localhost", "ip6-loopback"] or
      Enum.any?(@blocked_host_suffixes, &String.ends_with?(lower, &1)) or
      (not String.contains?(lower, ".") and not String.contains?(lower, ":"))
  end

  defp allowed_schemes(true), do: ["https", "http"]
  defp allowed_schemes(false), do: ["https"]

  defp allow_http_default? do
    Application.get_env(:mensaplan, :environment, :dev) != :prod
  end
end
