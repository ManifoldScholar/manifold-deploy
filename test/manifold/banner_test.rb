require_relative "../test_helper"

class BannerTest < Minitest::Test
  def test_render_returns_non_empty_art
    refute_empty Manifold::Banner.render("Hi")
  end

  def test_print_writes_one_block_per_row_to_injected_io
    io = StringIO.new
    Manifold::Banner.print(%w[One Two], io: io)
    refute_empty io.string
    assert_operator io.string.lines.count, :>=, 2
  end
end
