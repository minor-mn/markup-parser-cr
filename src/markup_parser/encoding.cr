module MarkupParser
  # :nodoc:
  module Encoding
    SNIFF_LIMIT = 1024

    # iconv names to try, in order, for labels whose real-world meaning differs
    # from the strict iconv encoding: Japanese text labelled Shift_JIS or EUC-JP
    # commonly contains the Windows extensions.
    SHIFT_JIS = ["CP932", "WINDOWS-31J", "SHIFT_JIS"]
    EUC_JP    = ["CP51932", "EUC-JP-MS", "EUCJP-MS", "EUC-JP"]
    ALIASES   = {
      "shift_jis" => SHIFT_JIS, "shift-jis" => SHIFT_JIS, "sjis" => SHIFT_JIS, "x-sjis" => SHIFT_JIS,
      "ms_kanji" => SHIFT_JIS, "csshiftjis" => SHIFT_JIS, "windows-31j" => SHIFT_JIS,
      "ms932" => SHIFT_JIS, "cp932" => SHIFT_JIS,
      "euc-jp" => EUC_JP, "x-euc-jp" => EUC_JP, "cseucpkdfmtjapanese" => EUC_JP,
    }

    # In HTML these labels mean windows-1252.
    WINDOWS_1252 = ["WINDOWS-1252", "CP1252"]
    HTML_ALIASES = {
      "iso-8859-1" => WINDOWS_1252, "iso8859-1" => WINDOWS_1252, "iso_8859-1" => WINDOWS_1252,
      "latin1" => WINDOWS_1252, "l1" => WINDOWS_1252, "ascii" => WINDOWS_1252, "us-ascii" => WINDOWS_1252,
    }

    # Declarations are only found in ASCII-compatible input, so one of these
    # cannot be true.
    WIDE = /\A(utf-?(16|32)|(iso-10646-)?ucs-?[24])/

    def self.decode(bytes : Bytes, html : Bool) : String
      if bytes.size >= 3 && bytes[0] == 0xef && bytes[1] == 0xbb && bytes[2] == 0xbf
        return String.new(bytes[3..])
      end
      if bytes.size >= 2
        return transcode(bytes[2..], "UTF-16LE", html) if bytes[0] == 0xff && bytes[1] == 0xfe
        return transcode(bytes[2..], "UTF-16BE", html) if bytes[0] == 0xfe && bytes[1] == 0xff
        return transcode(bytes, "UTF-16LE", html) if bytes[0] == 0x3c && bytes[1] == 0x00
        return transcode(bytes, "UTF-16BE", html) if bytes[0] == 0x00 && bytes[1] == 0x3c
      end

      name = sniff(bytes, html).try(&.downcase)
      if name.nil? || name == "utf-8" || name == "utf8" || name.matches?(WIDE)
        String.new(bytes)
      else
        transcode(bytes, name, html)
      end
    end

    private def self.transcode(bytes : Bytes, name : String, html : Bool) : String
      names = ALIASES[name]? || (html ? HTML_ALIASES[name]? : nil) || [name]
      names = names.select { |candidate| supported?(candidate) }
      # Unknown encoding name: fall back to UTF-8.
      return String.new(bytes) if names.empty?

      names.each do |candidate|
        return String.new(bytes, candidate)
      rescue ArgumentError
        # Invalid bytes for this candidate.
      end
      raise ParseError.new("Input is not valid #{name}", 1, 1) unless html
      String.new(bytes, names.first, invalid: :skip)
    end

    private def self.supported?(name : String) : Bool
      String.new(Bytes.empty, name)
      true
    rescue ArgumentError
      false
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
