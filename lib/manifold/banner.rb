require "tty-font"
require "pastel"

module Manifold
  # Renders the startup banner
  module Banner
    module_function

    GRADIENT = %i[bright_magenta magenta bright_blue blue].freeze

    # @param text [String] the word to render as figlet-style ASCII art
    # @param io [IO] the output stream
    # @return [void]
    def print(text = ["Welcome to", "Manifold"], io: $stdout)
      rows = [text].flatten
      rows.each_with_index do |content, index|
        font = index == rows.length - 1 ? :starwars : :straight
        io.puts render(content, font)
      end
    end

    # @return [String] the colorized, multi-line banner
    def render(text, font = :straight)
      pastel = Pastel.new
      font = TTY::Font.new(font)

      pastel.green.bold(font.write(text))
    end
  end
end
