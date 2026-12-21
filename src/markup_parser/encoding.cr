module MarkupParser
  # :nodoc:
  module Encoding
    SNIFF_LIMIT = 1024

    def self.decode(bytes : Bytes, html : Bool) : String
      if bytes.size >= 3 && bytes[0] == 0xef && bytes[1] == 0xbb && bytes[2] == 0xbf
        return String.new(bytes[3..])
      end
      if bytes.size >= 2
        return transcode(bytes[2..], "UTF-16LE") if bytes[0] == 0xff && bytes[1] == 0xfe
        return transcode(bytes[2..], "UTF-16BE") if bytes[0] == 0xfe && bytes[1] == 0xff
        return transcode(bytes, "UTF-16LE") if bytes[0] == 0x3c && bytes[1] == 0x00
        return transcode(bytes, "UTF-16BE") if bytes[0] == 0x00 && bytes[1] == 0x3c
      end

      name = sniff(bytes, html)
      if name.nil? || name.compare("utf-8", case_insensitive: true) == 0 || name.compare("utf8", case_insensitive: true) == 0
        String.new(bytes)
      else
        transcode(bytes, name)
      end
    end

    private def self.transcode(bytes : Bytes, encoding : String) : String
      String.new(bytes, encoding, invalid: :skip)
    rescue ArgumentError
      # Unknown encoding name: fall back to UTF-8.
      String.new(bytes)
    end

    private def self.sniff(bytes : Bytes, html : Bool) : String?
      head = String.build do |io|
        bytes[0, Math.min(bytes.size, SNIFF_LIMIT)].each { |byte| io << byte.unsafe_chr }
      end
      if html
        head.match(/<meta[^>]*?charset\s*=\s*["']?\s*([A-Za-z0-9._:-]+)/i).try(&.[1])
      else
        head.match(/\A<\?xml[^>]*?encoding\s*=\s*["']([A-Za-z][A-Za-z0-9._-]*)["']/).try(&.[1])
      end
    end
  end
end
