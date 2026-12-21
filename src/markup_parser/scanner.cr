module MarkupParser
  # :nodoc:
  #
  # Cursor over a UTF-8 string. Positions are byte offsets.
  class Scanner
    getter source : String

    def initialize(@source : String)
      @reader = Char::Reader.new(@source)
    end

    def size : Int32
      @source.bytesize
    end

    def pos : Int32
      @reader.pos
    end

    def pos=(value : Int32)
      @reader.pos = value
    end

    def eof? : Bool
      @reader.pos >= @source.bytesize
    end

    # Current character (`'\0'` at the end of input).
    def peek : Char
      @reader.current_char
    end

    # Returns the current character and moves past it.
    def advance : Char
      char = @reader.current_char
      @reader.next_char if @reader.pos < @source.bytesize
      char
    end

    # Moves forward by *count* bytes.
    def skip(count : Int32) : Nil
      @reader.pos = Math.min(@reader.pos + count, @source.bytesize)
    end

    def byte_at(index : Int32) : UInt8
      @source.to_unsafe[index]
    end

    def byte_at?(index : Int32) : UInt8?
      0 <= index < @source.bytesize ? @source.to_unsafe[index] : nil
    end

    def starts_with?(string : String, at : Int32 = pos) : Bool
      return false if at + string.bytesize > @source.bytesize
      (@source.to_unsafe + at).memcmp(string.to_unsafe, string.bytesize) == 0
    end

    # ASCII case-insensitive match. *string* must be lowercase.
    def starts_with_ci?(string : String, at : Int32 = pos) : Bool
      return false if at + string.bytesize > @source.bytesize
      string.bytesize.times do |i|
        byte = @source.to_unsafe[at + i]
        byte += 32 if 0x41 <= byte <= 0x5a
        return false unless byte == string.to_unsafe[i]
      end
      true
    end

    def index(string : String, from : Int32 = pos) : Int32?
      @source.byte_index(string, from)
    end

    def slice(from : Int32, to : Int32) : String
      @source.byte_slice(from, to - from)
    end

    # 1-based line and column of the byte offset *at*.
    def location(at : Int32 = pos) : {Int32, Int32}
      line = 1
      column = 1
      reader = Char::Reader.new(@source)
      while reader.pos < at && reader.pos < @source.bytesize
        if reader.current_char == '\n'
          line += 1
          column = 1
        else
          column += 1
        end
        reader.next_char
      end
      {line, column}
    end
  end
end
