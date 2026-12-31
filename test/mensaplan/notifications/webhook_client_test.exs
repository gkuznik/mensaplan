defmodule Mensaplan.Notifications.WebhookClientTest do
  use ExUnit.Case, async: true

  alias Mensaplan.Notifications.Channel
  alias Mensaplan.Notifications.WebhookClient

  describe "detect_type/1" do
    test "auto-detects supported webhook providers from URL" do
      assert WebhookClient.detect_type("https://mattermost.in.tum.de/hooks/abc123") ==
               "mattermost"

      assert WebhookClient.detect_type("https://chat.example.org/mattermost/hooks/xyz") ==
               "mattermost"

      assert WebhookClient.detect_type("https://discord.com/api/webhooks/123/secret") == "discord"

      assert WebhookClient.detect_type("https://discordapp.com/api/webhooks/123/secret") ==
               "discord"

      assert WebhookClient.detect_type("https://hooks.slack.com/services/T0/B0/XX") == "slack"
      assert WebhookClient.detect_type("https://tum.webhook.office.com/webhookb2/abc") == "teams"

      assert WebhookClient.detect_type("https://prod-01.westeurope.logic.azure.com/workflows/1") ==
               "teams"

      assert WebhookClient.detect_type("https://ntfy.sh/my-mensa-topic") == "ntfy"
      assert WebhookClient.detect_type("https://ntfy.example.com/lunch") == "ntfy"
      assert WebhookClient.detect_type("https://example.com/custom-webhook") == "json"
    end
  end

  describe "public_ip?/1 and SSRF validation" do
    test "blocks private, loopback, link-local, CGNAT, and IPv4-mapped private IPs" do
      refute WebhookClient.public_ip?({127, 0, 0, 1})
      refute WebhookClient.public_ip?({10, 0, 0, 1})
      refute WebhookClient.public_ip?({172, 16, 0, 1})
      refute WebhookClient.public_ip?({192, 168, 1, 1})
      refute WebhookClient.public_ip?({169, 254, 169, 254})
      refute WebhookClient.public_ip?({100, 64, 0, 1})
      refute WebhookClient.public_ip?({0, 0, 0, 0})
      refute WebhookClient.public_ip?({0, 0, 0, 0, 0, 0, 0, 1})
      refute WebhookClient.public_ip?({0xFC00, 0, 0, 0, 0, 0, 0, 1})
      refute WebhookClient.public_ip?({0xFE80, 0, 0, 0, 0, 0, 0, 1})
      refute WebhookClient.public_ip?({0, 0, 0, 0, 0, 0xFFFF, 0x7F00, 0x0001})

      assert WebhookClient.public_ip?({93, 184, 216, 34})
      assert WebhookClient.public_ip?({0x2606, 0x2800, 0x0220, 0x0001, 0, 0, 0, 0x0068})
    end

    test "rejects private hosts, userinfo, non-HTTPS when disallowed, and private DNS responses" do
      assert {:error, _} =
               WebhookClient.validate_url("http://example.com/hook", allow_http: false)

      assert {:error, _} = WebhookClient.validate_url("https://user:pass@example.com/hook")
      assert {:error, _} = WebhookClient.validate_url("https://localhost/hook")
      assert {:error, _} = WebhookClient.validate_url("https://db/hook")
      assert {:error, _} = WebhookClient.validate_url("https://127.0.0.1/hook")
      assert {:error, _} = WebhookClient.validate_url("https://169.254.169.254/latest/meta-data/")

      assert {:error, _} =
               WebhookClient.validate_url("https://rebind.example.com/hook",
                 dns_resolver: fn _ -> {:ok, [{93, 184, 216, 34}, {10, 0, 0, 5}]} end
               )

      assert {:ok, %{ip: {93, 184, 216, 34}, host: "hooks.example.com"}} =
               WebhookClient.validate_url("https://hooks.example.com/mensa",
                 dns_resolver: fn _ -> {:ok, [{93, 184, 216, 34}]} end
               )
    end
  end

  describe "deliver/3" do
    test "pins resolved public IP, sets Host header, and signs JSON webhooks with HMAC-SHA256" do
      channel = %Channel{
        kind: "webhook",
        webhook_type: "json",
        target: "https://hooks.example.com/mensa",
        webhook_secret: "test_secret"
      }

      parent = self()

      http_post = fn pinned_url, body, headers, original_host ->
        send(parent, {:http_post, pinned_url, body, headers, original_host})
        {:ok, %{status: 200}}
      end

      assert :ok ==
               WebhookClient.deliver(channel, {:json, %{"event" => "dish.scheduled"}},
                 dns_resolver: fn _ -> {:ok, [{93, 184, 216, 34}]} end,
                 http_post: http_post
               )

      assert_received {:http_post, "https://93.184.216.34/mensa", body, headers,
                       "hooks.example.com"}

      headers_map = Map.new(headers)
      assert headers_map["host"] == "hooks.example.com"

      assert headers_map["x-mensaplan-signature"] ==
               WebhookClient.sign_payload("test_secret", body)
    end

    test "classifies 429/5xx/network as transient and 4xx as permanent" do
      channel = %Channel{
        kind: "webhook",
        webhook_type: "discord",
        target: "https://discord.com/api/webhooks/1/tok"
      }

      resolver = fn _ -> {:ok, [{162, 159, 135, 232}]} end

      assert {:error, :transient, _} =
               WebhookClient.deliver(channel, {:json, %{}},
                 dns_resolver: resolver,
                 http_post: fn _, _, _, _ -> {:ok, %{status: 429}} end
               )

      assert {:error, :transient, _} =
               WebhookClient.deliver(channel, {:json, %{}},
                 dns_resolver: resolver,
                 http_post: fn _, _, _, _ -> {:ok, %{status: 503}} end
               )

      assert {:error, :permanent, _} =
               WebhookClient.deliver(channel, {:json, %{}},
                 dns_resolver: resolver,
                 http_post: fn _, _, _, _ -> {:ok, %{status: 404}} end
               )
    end
  end
end
