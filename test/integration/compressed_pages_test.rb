require "test_helper"

class CompressedPagesTest < ActionDispatch::IntegrationTest
  setup do
    sign_in users(:family_admin)
  end

  test "sends pages gzipped to a browser that accepts it" do
    get transactions_path, headers: { "Accept-Encoding" => "gzip" }

    assert_response :ok
    assert_equal "gzip", response.headers["content-encoding"]
    assert_includes ActiveSupport::Gzip.decompress(response.body), "<html"
  end

  test "sends pages as they are to a client that does not ask for gzip" do
    get transactions_path

    assert_response :ok
    assert_nil response.headers["content-encoding"]
  end
end
