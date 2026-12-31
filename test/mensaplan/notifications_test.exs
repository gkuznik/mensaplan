defmodule Mensaplan.NotificationsTest do
  use Mensaplan.DataCase, async: true

  import Swoosh.TestAssertions
  import Mensaplan.AccountsFixtures
  import Mensaplan.MensaFixtures

  alias Mensaplan.Notifications
  alias Mensaplan.Notifications.Channel

  describe "Discord email provisioning & verification" do
    test "auto-provisions pre-verified Discord email channel only when user has no channels" do
      user = user_fixture(%{email: "alice@tum.de", email_verified: true})

      assert {:ok, %Channel{} = channel} =
               Notifications.maybe_provision_discord_email_channel(user)

      assert channel.kind == "email"
      assert channel.target == "alice@tum.de"
      assert Channel.verified?(channel)

      # Calling again is a no-op
      assert :noop == Notifications.maybe_provision_discord_email_channel(user)
      assert length(Notifications.list_channels(user.id)) == 1
    end

    test "does not auto-provision when Discord email is unverified" do
      user = user_fixture(%{email: "bob@tum.de", email_verified: false})
      assert :noop == Notifications.maybe_provision_discord_email_channel(user)
      assert Notifications.list_channels(user.id) == []
    end

    test "enforces verification resend cooldown on unverified non-Discord email" do
      user = user_fixture()

      {:ok, channel} =
        Notifications.create_channel(user, %{
          "name" => "Work",
          "kind" => "email",
          "target" => "work@example.com"
        })

      assert_email_sent(to: "work@example.com")
      refute Channel.verified?(channel)
      assert {:error, :cooldown} == Notifications.send_verification_email(channel, "en")
    end
  end

  describe "authorization and quotas" do
    test "prevents creating a rule with another user's channel" do
      owner = user_fixture(%{email: "owner@tum.de", email_verified: true})
      attacker = user_fixture()
      {:ok, owner_channel} = Notifications.add_discord_email_channel(owner)

      assert {:error, changeset} =
               Notifications.create_rule(attacker, %{
                 "channel_id" => owner_channel.id,
                 "pattern" => "pfannkuchen*",
                 "lead_hours" => 3,
                 "locale" => "de"
               })

      assert %{channel_id: ["is invalid"]} = errors_on(changeset)
    end

    test "enforces max channels per user quota" do
      user = user_fixture()

      for idx <- 1..Notifications.max_channels_per_user() do
        assert {:ok, _} =
                 Notifications.create_channel(user, %{
                   "name" => "Email #{idx}",
                   "kind" => "email",
                   "target" => "user#{idx}@example.com"
                 })
      end

      assert {:error, :quota_exceeded} ==
               Notifications.create_channel(user, %{
                 "name" => "Too Many",
                 "kind" => "email",
                 "target" => "overflow@example.com"
               })
    end
  end

  describe "preview_matching_dishes/3" do
    test "returns strict matches across DE/EN names and filters by canteen" do
      dish_fixture(%{
        name_de: "Pfannkuchen mit Apfelmus",
        name_en: "Pancakes with apple sauce",
        canteen: "mensa-garching"
      })

      dish_fixture(%{
        name_de: "Süße Pfannkuchen",
        name_en: "Sweet Pancakes",
        canteen: "mensa-garching"
      })

      dish_fixture(%{
        name_de: "Pfannkuchen mit Zimt",
        name_en: "Cinnamon Pancakes",
        canteen: "stucafe-garching"
      })

      # Strict start-to-end: pfannkuchen* skips "Süße Pfannkuchen"
      assert {:ok, %{count: 2}} = Notifications.preview_matching_dishes("pfannkuchen*")

      assert {:ok, %{count: 1, sample: [dish]}} =
               Notifications.preview_matching_dishes("pfannkuchen*", "mensa-garching")

      assert dish.name_de == "Pfannkuchen mit Apfelmus"

      # Wildcard both sides matches all 3
      assert {:ok, %{count: 3}} = Notifications.preview_matching_dishes("*pancake*")
    end
  end
end
