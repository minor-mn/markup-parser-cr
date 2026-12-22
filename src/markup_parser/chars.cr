module MarkupParser
  # :nodoc:
  #
  # Character classes of XML 1.0.
  module Chars
    def self.xml?(char : Char) : Bool
      code = char.ord
      return code == 0x09 || code == 0x0a || code == 0x0d if code < 0x20
      code != 0xfffe && code != 0xffff
    end

    def self.name_start?(char : Char) : Bool
      return true if char.ascii_letter? || char == '_' || char == ':'
      code = char.ord
      return false if code < 0xc0
      case code
      when 0xc0..0xd6, 0xd8..0xf6, 0xf8..0x2ff, 0x370..0x37d, 0x37f..0x1fff,
           0x200c..0x200d, 0x2070..0x218f, 0x2c00..0x2fef, 0x3001..0xd7ff,
           0xf900..0xfdcf, 0xfdf0..0xfffd, 0x10000..0xeffff
        true
      else
        false
      end
    end

    def self.name?(char : Char) : Bool
      return true if name_start?(char) || char.ascii_number? || char == '-' || char == '.'
      code = char.ord
      code == 0xb7 || 0x300 <= code <= 0x36f || 0x203f <= code <= 0x2040
    end
  end
end
