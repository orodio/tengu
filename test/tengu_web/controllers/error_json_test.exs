defmodule TenguWeb.ErrorJSONTest do
  use TenguWeb.ConnCase, async: true

  test "renders 404" do
    assert TenguWeb.ErrorJSON.render("404.json", %{}) == %{errors: %{detail: "Not Found"}}
  end

  test "renders 500" do
    assert TenguWeb.ErrorJSON.render("500.json", %{}) ==
             %{errors: %{detail: "Internal Server Error"}}
  end
end
