module MarkupParser
  class Error < Exception
  end

  # Raised by `MarkupParser.parse_xml` when the input is not well-formed.
  class ParseError < Error
    getter line_number : Int32
    getter column_number : Int32

    def initialize(message : String, @line_number : Int32, @column_number : Int32)
      super("#{message} at line #{@line_number}, column #{@column_number}")
    end
  end
end
