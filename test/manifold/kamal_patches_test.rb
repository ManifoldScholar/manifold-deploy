require "test_helper"
require "manifold/kamal_patches"

# Guards the monkey patches against Kamal version drift: if a future Kamal bump
# renames or reshapes a patched method, these fail instead of a deploy silently
# demanding credentials for a public image.
class KamalPatchesTest < Minitest::Test
  def test_server_only_registry_validates_without_credentials
    registry = Kamal::Configuration::Registry.new(
      config: { "registry" => { "server" => Manifold::Config::GHCR_SERVER } },
      secrets: {}
    )

    assert_equal Manifold::Config::GHCR_SERVER, registry.server
    assert_nil registry.password
  end

  def test_login_skipped_when_no_password_configured
    command = Kamal::Commands::Registry.allocate
    registry = Kamal::Configuration::Registry.new(
      config: { "registry" => { "server" => Manifold::Config::GHCR_SERVER } },
      secrets: {}
    )

    assert_nil command.login(registry_config: registry)
  end

  def test_image_tag_is_interpreted_as_version
    config = image_version_double.new
    config.raw_image = "manifoldscholar/manifold-api:v10"

    assert_equal "manifoldscholar/manifold-api", config.image
    assert_equal "v10", config.version
  end

  def test_untagged_image_falls_back_to_git_version
    config = image_version_double.new
    config.raw_image = "manifold-api"

    assert_equal "manifold-api", config.image
    assert_equal "gitsha", config.version
  end

  private

  def image_version_double
    Class.new do
      prepend Manifold::KamalPatches::ImageVersion
      attr_writer :raw_image
      def image = @raw_image
      def raw_config = Struct.new(:image).new(@raw_image)
      def git_version = "gitsha"
    end
  end
end
