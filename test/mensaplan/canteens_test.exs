defmodule Mensaplan.CanteensTest do
  use ExUnit.Case, async: true

  alias Mensaplan.Canteens
  alias Mensaplan.Canteens.Canteen

  test "all/0 returns configured canteens with required fields" do
    canteens = Canteens.all()
    assert length(canteens) >= 2

    assert Enum.map(canteens, & &1.id) == ["mensa-garching", "stubistro-garching"]

    for %Canteen{} = canteen <- canteens do
      assert is_binary(canteen.id) and canteen.id != ""
      assert is_binary(canteen.name) and canteen.name != ""
      assert is_binary(canteen.short_name) and canteen.short_name != ""
      assert String.starts_with?(canteen.image, "/images/")
    end
  end

  test "default/0 and default_id/0 return mensa-garching" do
    assert Canteens.default_id() == "mensa-garching"
    assert Canteens.default().id == "mensa-garching"
    assert Canteens.default().name == "Mensa Garching"
    assert Canteens.default().image == "/images/og.svg"
  end

  test "get/1 and get!/1 look up canteens by id" do
    assert %Canteen{
             id: "stubistro-garching",
             name: "StuBistro Garching Boltzmannstraße 19",
             image: "/images/eg.svg"
           } = Canteens.get("stubistro-garching")

    assert Canteens.get("nonexistent") == nil
    assert Canteens.get(nil) == nil

    assert Canteens.get!("mensa-garching").id == "mensa-garching"

    assert_raise ArgumentError, fn ->
      Canteens.get!("nonexistent")
    end
  end

  test "valid?/1 validates canteen ids" do
    assert Canteens.valid?("mensa-garching")
    assert Canteens.valid?("stubistro-garching")
    refute Canteens.valid?("unknown-canteen")
    refute Canteens.valid?(nil)
  end
end
