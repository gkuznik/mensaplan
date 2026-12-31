defmodule Mensaplan.Notifications.DispatcherTest do
  use Mensaplan.DataCase, async: true

  import Swoosh.TestAssertions
  import Mensaplan.AccountsFixtures
  import Mensaplan.MensaFixtures

  alias Mensaplan.Notifications
  alias Mensaplan.Notifications.Channel
  alias Mensaplan.Notifications.Delivery
  alias Mensaplan.Notifications.Dispatcher
  alias Mensaplan.Repo

  defp verified_email_channel(user, email \\ "student@tum.de") do
    {:ok, user} =
      user
      |> Ecto.Changeset.change(email: email, email_verified: true)
      |> Repo.update()

    {:ok, channel} = Notifications.add_discord_email_channel(user)
    {user, channel}
  end

  defp webhook_channel(user, url, type \\ nil) do
    attrs =
      %{"name" => "Test Webhook", "kind" => "webhook", "target" => url}
      |> then(&if(type, do: Map.put(&1, "webhook_type", type), else: &1))

    {:ok, channel} =
      Notifications.create_channel(user, attrs,
        dns_resolver: fn _ -> {:ok, [{93, 184, 216, 34}]} end
      )

    channel
  end

  describe "dispatch_due/1" do
    test "groups matching DE and EN dishes per rule/day, respects canteen & lead_hours, and is idempotent" do
      user = user_fixture(%{name: "Hungry Student"})
      {user, channel} = verified_email_channel(user)

      # Wednesday 2026-01-14 (CET, UTC+1). 12:00 Berlin == 11:00 UTC.
      wednesday = ~D[2026-01-14]

      dish1 =
        dish_fixture(%{
          name_de: "Pfannkuchen mit Apfelmus",
          name_en: "Pancakes with apple sauce",
          fixed_price: 290,
          price_per_unit: 0,
          category: "Süßspeise",
          canteen: "mensa-garching",
          date: wednesday
        })

      dish2 =
        dish_fixture(%{
          name_de: "Gemüsepfanne",
          name_en: "Pancake Bites",
          fixed_price: 310,
          price_per_unit: 0,
          category: "Vegetarisch/fleischlos",
          canteen: "mensa-garching",
          date: wednesday
        })

      # Different canteen — should NOT match mensa-garching-scoped rule
      dish_fixture(%{
        name_de: "Pfannkuchen mit Zimt",
        name_en: "Cinnamon Pancakes",
        canteen: "stucafe-garching",
        date: wednesday
      })

      # Past date — should NEVER trigger
      dish_fixture(%{
        name_de: "Pfannkuchen gestern",
        name_en: "Yesterday Pancakes",
        canteen: "mensa-garching",
        date: ~D[2026-01-13]
      })

      # Rule created well before send_at: lead_hours = 3 (09:00 Berlin == 08:00 UTC)
      {:ok, rule} =
        Notifications.create_rule(user, %{
          "channel_id" => channel.id,
          "pattern" => "pfannkuchen* | pancake*",
          "canteen" => "mensa-garching",
          "lead_hours" => 3,
          "locale" => "de"
        })

      Repo.update_all(
        from(r in Mensaplan.Notifications.Rule, where: r.id == ^rule.id),
        set: [inserted_at: ~U[2026-01-10 00:00:00Z]]
      )

      # Before 09:00 Berlin (07:55 UTC) -> nothing sent
      assert {:ok, %{claimed: 0, retried: 0}} =
               Dispatcher.dispatch_due(now: ~U[2026-01-14 07:55:00Z], async: false)

      refute_email_sent()

      # At 09:00 Berlin (08:00 UTC) -> both matching dishes grouped in ONE German email
      assert {:ok, %{claimed: 2, retried: 0}} =
               Dispatcher.dispatch_due(now: ~U[2026-01-14 08:00:00Z], async: false)

      assert_email_sent(fn email ->
        assert email.to == [{"", "student@tum.de"}]
        assert email.subject =~ "2 passende Gerichte"
        assert email.text_body =~ dish1.name_de
        assert email.text_body =~ dish2.name_de
        refute email.text_body =~ "Pfannkuchen mit Zimt"
        assert email.headers["List-Unsubscribe-Post"] == "List-Unsubscribe=One-Click"
      end)

      # Running sweep again is strictly idempotent
      assert {:ok, %{claimed: 0, retried: 0}} =
               Dispatcher.dispatch_due(now: ~U[2026-01-14 08:05:00Z], async: false)

      refute_email_sent()

      # Adding a NEW matching dish later that morning sends ONLY the new dish
      dish3 =
        dish_fixture(%{
          name_de: "Pfannkuchen Spezial",
          name_en: "Special Pancakes",
          canteen: "mensa-garching",
          date: wednesday
        })

      assert {:ok, %{claimed: 1, retried: 0}} =
               Dispatcher.dispatch_due(now: ~U[2026-01-14 09:00:00Z], async: false)

      assert_email_sent(fn email ->
        assert email.subject =~ dish3.name_de
        refute email.text_body =~ dish1.name_de
        true
      end)
    end

    test "sends day-before (-18h) notifications in English across all canteens when canteen is nil" do
      user = user_fixture()
      {user, channel} = verified_email_channel(user, "en-user@tum.de")

      # Thursday 2026-01-15: -18h before 12:00 Berlin == Wed 2026-01-14 18:00 Berlin (17:00 UTC)
      thursday = ~D[2026-01-15]

      dish =
        dish_fixture(%{
          name_de: "Kaiserschmarrn mit Apfelmus",
          name_en: "Shredded Pancake with Apple Sauce",
          canteen: "stucafe-garching",
          date: thursday
        })

      {:ok, rule} =
        Notifications.create_rule(user, %{
          "channel_id" => channel.id,
          "pattern" => "*pancake*",
          "canteen" => "",
          "lead_hours" => 18,
          "locale" => "en"
        })

      Repo.update_all(
        from(r in Mensaplan.Notifications.Rule, where: r.id == ^rule.id),
        set: [inserted_at: ~U[2026-01-10 00:00:00Z]]
      )

      assert {:ok, %{claimed: 1, retried: 0}} =
               Dispatcher.dispatch_due(now: ~U[2026-01-14 17:00:00Z], async: false)

      assert_email_sent(fn email ->
        assert email.subject =~ dish.name_en
        assert email.text_body =~ "StuBistro Garching"
      end)
    end

    test "skips unverified email channels" do
      user = user_fixture()

      {:ok, channel} =
        Notifications.create_channel(user, %{
          "name" => "Other Email",
          "kind" => "email",
          "target" => "unverified@tum.de"
        })

      # Flush the verification email sent during channel creation
      assert_email_sent(to: "unverified@tum.de")

      date = ~D[2026-01-14]
      dish_fixture(%{name_de: "Pfannkuchen", date: date})

      {:ok, rule} =
        Notifications.create_rule(user, %{
          "channel_id" => channel.id,
          "pattern" => "pfannkuchen*",
          "lead_hours" => 3,
          "locale" => "de"
        })

      Repo.update_all(
        from(r in Mensaplan.Notifications.Rule, where: r.id == ^rule.id),
        set: [inserted_at: ~U[2026-01-10 00:00:00Z]]
      )

      assert {:ok, %{claimed: 0, retried: 0}} =
               Dispatcher.dispatch_due(now: ~U[2026-01-14 08:00:00Z], async: false)

      refute_email_sent()
    end

    test "delivers Mattermost webhook payloads and retries transient failures" do
      user = user_fixture()
      channel = webhook_channel(user, "https://mattermost.in.tum.de/hooks/abc123")
      assert channel.webhook_type == "mattermost"

      date = ~D[2026-01-14]
      dish_fixture(%{name_de: "Pfannkuchen", name_en: "Pancakes", date: date})

      {:ok, rule} =
        Notifications.create_rule(user, %{
          "channel_id" => channel.id,
          "pattern" => "pfannkuchen*",
          "lead_hours" => 0,
          "locale" => "de"
        })

      Repo.update_all(
        from(r in Mensaplan.Notifications.Rule, where: r.id == ^rule.id),
        set: [inserted_at: ~U[2026-01-10 00:00:00Z]]
      )

      resolver = fn _ -> {:ok, [{93, 184, 216, 34}]} end

      # First attempt returns 503 -> queued for retry
      assert {:ok, %{claimed: 1, retried: 0}} =
               Dispatcher.dispatch_due(
                 now: ~U[2026-01-14 11:00:00Z],
                 async: false,
                 webhook_opts: [
                   dns_resolver: resolver,
                   http_post: fn _, _, _, _ -> {:ok, %{status: 503}} end
                 ]
               )

      [delivery] = Repo.all(Delivery)
      assert delivery.status == "pending"
      assert delivery.attempts == 1
      assert delivery.next_retry_at == ~U[2026-01-14 11:05:00Z]

      # Retry 5 minutes later succeeds with Mattermost attachment payload
      parent = self()

      assert {:ok, %{claimed: 0, retried: 1}} =
               Dispatcher.dispatch_due(
                 now: ~U[2026-01-14 11:05:00Z],
                 async: false,
                 webhook_opts: [
                   dns_resolver: resolver,
                   http_post: fn _url, body, _headers, _host ->
                     send(parent, {:delivered, Jason.decode!(body)})
                     {:ok, %{status: 200}}
                   end
                 ]
               )

      assert_received {:delivered,
                       %{"text" => text, "attachments" => [%{"title" => "Pfannkuchen"}]}}

      assert text =~ "Pfannkuchen"

      assert Repo.get!(Delivery, delivery.id).status == "sent"
    end

    test "pauses channel after consecutive permanent failures" do
      user = user_fixture()
      channel = webhook_channel(user, "https://hooks.slack.com/services/T0/B0/XX")

      # Prime channel to 4 failures so the next permanent failure trips the circuit breaker (5)
      Repo.update_all(
        from(c in Channel, where: c.id == ^channel.id),
        set: [consecutive_failures: 4]
      )

      date = ~D[2026-01-14]
      dish_fixture(%{name_de: "Pfannkuchen", date: date})

      {:ok, rule} =
        Notifications.create_rule(user, %{
          "channel_id" => channel.id,
          "pattern" => "pfannkuchen*",
          "lead_hours" => 0,
          "locale" => "en"
        })

      Repo.update_all(
        from(r in Mensaplan.Notifications.Rule, where: r.id == ^rule.id),
        set: [inserted_at: ~U[2026-01-10 00:00:00Z]]
      )

      assert {:ok, %{claimed: 1, retried: 0}} =
               Dispatcher.dispatch_due(
                 now: ~U[2026-01-14 11:00:00Z],
                 async: false,
                 webhook_opts: [
                   dns_resolver: fn _ -> {:ok, [{93, 184, 216, 34}]} end,
                   http_post: fn _, _, _, _ -> {:ok, %{status: 404}} end
                 ]
               )

      updated_channel = Repo.get!(Channel, channel.id)
      assert updated_channel.consecutive_failures == 5
      assert updated_channel.disabled_reason =~ "Paused after 5 consecutive failures"
    end
  end

  describe "prune_old_deliveries/1" do
    test "deletes records older than retention threshold and keeps recent ones" do
      user = user_fixture()
      {user, channel} = verified_email_channel(user)
      dish = dish_fixture(%{name_de: "Pfannkuchen"})

      {:ok, rule} =
        Notifications.create_rule(user, %{
          "channel_id" => channel.id,
          "pattern" => "pfannkuchen*",
          "lead_hours" => 3,
          "locale" => "de"
        })

      old_ts =
        DateTime.utc_now() |> DateTime.add(-40 * 86_400, :second) |> DateTime.truncate(:second)

      new_ts = DateTime.utc_now() |> DateTime.truncate(:second)

      Repo.insert_all(Delivery, [
        %{
          rule_id: rule.id,
          dish_id: dish.id,
          canteen: "mensa-garching",
          served_date: ~D[2026-01-01],
          status: "sent",
          attempts: 1,
          inserted_at: old_ts,
          updated_at: old_ts
        },
        %{
          rule_id: rule.id,
          dish_id: dish.id,
          canteen: "mensa-garching",
          served_date: ~D[2026-01-02],
          status: "sent",
          attempts: 1,
          inserted_at: new_ts,
          updated_at: new_ts
        }
      ])

      assert {:ok, 1} = Dispatcher.prune_old_deliveries(30)
      assert [%{served_date: ~D[2026-01-02]}] = Repo.all(Delivery)
    end
  end
end
