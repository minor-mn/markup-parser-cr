module MarkupParser
  # :nodoc:
  #
  # Named character references known to the HTML parser: the HTML 4 set plus
  # the uppercase legacy aliases.
  module Entities
    # U+00A0..U+00FF, in code point order.
    LATIN1 = %w(
      nbsp iexcl cent pound curren yen brvbar sect uml copy ordf laquo not shy reg macr
      deg plusmn sup2 sup3 acute micro para middot cedil sup1 ordm raquo frac14 frac12 frac34 iquest
      Agrave Aacute Acirc Atilde Auml Aring AElig Ccedil Egrave Eacute Ecirc Euml Igrave Iacute Icirc Iuml
      ETH Ntilde Ograve Oacute Ocirc Otilde Ouml times Oslash Ugrave Uacute Ucirc Uuml Yacute THORN szlig
      agrave aacute acirc atilde auml aring aelig ccedil egrave eacute ecirc euml igrave iacute icirc iuml
      eth ntilde ograve oacute ocirc otilde ouml divide oslash ugrave uacute ucirc uuml yacute thorn yuml
    )

    OTHERS = {
      "quot" => 34, "amp" => 38, "apos" => 39, "lt" => 60, "gt" => 62,
      "QUOT" => 34, "AMP" => 38, "LT" => 60, "GT" => 62, "COPY" => 169, "REG" => 174,
      "OElig" => 338, "oelig" => 339, "Scaron" => 352, "scaron" => 353, "Yuml" => 376,
      "fnof" => 402, "circ" => 710, "tilde" => 732,
      "Alpha" => 913, "Beta" => 914, "Gamma" => 915, "Delta" => 916, "Epsilon" => 917, "Zeta" => 918,
      "Eta" => 919, "Theta" => 920, "Iota" => 921, "Kappa" => 922, "Lambda" => 923, "Mu" => 924,
      "Nu" => 925, "Xi" => 926, "Omicron" => 927, "Pi" => 928, "Rho" => 929, "Sigma" => 931,
      "Tau" => 932, "Upsilon" => 933, "Phi" => 934, "Chi" => 935, "Psi" => 936, "Omega" => 937,
      "alpha" => 945, "beta" => 946, "gamma" => 947, "delta" => 948, "epsilon" => 949, "zeta" => 950,
      "eta" => 951, "theta" => 952, "iota" => 953, "kappa" => 954, "lambda" => 955, "mu" => 956,
      "nu" => 957, "xi" => 958, "omicron" => 959, "pi" => 960, "rho" => 961, "sigmaf" => 962,
      "sigma" => 963, "tau" => 964, "upsilon" => 965, "phi" => 966, "chi" => 967, "psi" => 968,
      "omega" => 969, "thetasym" => 977, "upsih" => 978, "piv" => 982,
      "ensp" => 8194, "emsp" => 8195, "thinsp" => 8201, "zwnj" => 8204, "zwj" => 8205,
      "lrm" => 8206, "rlm" => 8207, "ndash" => 8211, "mdash" => 8212, "lsquo" => 8216,
      "rsquo" => 8217, "sbquo" => 8218, "ldquo" => 8220, "rdquo" => 8221, "bdquo" => 8222,
      "dagger" => 8224, "Dagger" => 8225, "bull" => 8226, "hellip" => 8230, "permil" => 8240,
      "prime" => 8242, "Prime" => 8243, "lsaquo" => 8249, "rsaquo" => 8250, "oline" => 8254,
      "frasl" => 8260, "euro" => 8364, "image" => 8465, "weierp" => 8472, "real" => 8476,
      "trade" => 8482, "alefsym" => 8501,
      "larr" => 8592, "uarr" => 8593, "rarr" => 8594, "darr" => 8595, "harr" => 8596, "crarr" => 8629,
      "lArr" => 8656, "uArr" => 8657, "rArr" => 8658, "dArr" => 8659, "hArr" => 8660,
      "forall" => 8704, "part" => 8706, "exist" => 8707, "empty" => 8709, "nabla" => 8711,
      "isin" => 8712, "notin" => 8713, "ni" => 8715, "prod" => 8719, "sum" => 8721, "minus" => 8722,
      "lowast" => 8727, "radic" => 8730, "prop" => 8733, "infin" => 8734, "ang" => 8736,
      "and" => 8743, "or" => 8744, "cap" => 8745, "cup" => 8746, "int" => 8747, "there4" => 8756,
      "sim" => 8764, "cong" => 8773, "asymp" => 8776, "ne" => 8800, "equiv" => 8801, "le" => 8804,
      "ge" => 8805, "sub" => 8834, "sup" => 8835, "nsub" => 8836, "sube" => 8838, "supe" => 8839,
      "oplus" => 8853, "otimes" => 8855, "perp" => 8869, "sdot" => 8901,
      "lceil" => 8968, "rceil" => 8969, "lfloor" => 8970, "rfloor" => 8971,
      "lang" => 10216, "rang" => 10217, "loz" => 9674,
      "spades" => 9824, "clubs" => 9827, "hearts" => 9829, "diams" => 9830,
    }

    TABLE = begin
      table = {} of String => Char
      LATIN1.each_with_index { |name, index| table[name] = (160 + index).chr }
      OTHERS.each { |name, code| table[name] = code.chr }
      table
    end

    # Longest name that may be written without a trailing semicolon.
    LEGACY_MAX_SIZE = 6

    # Replacements for numeric references in the C1 range (windows-1252).
    C1 = [
      0x20ac, 0x81, 0x201a, 0x0192, 0x201e, 0x2026, 0x2020, 0x2021,
      0x02c6, 0x2030, 0x0160, 0x2039, 0x0152, 0x8d, 0x017d, 0x8f,
      0x90, 0x2018, 0x2019, 0x201c, 0x201d, 0x2022, 0x2013, 0x2014,
      0x02dc, 0x2122, 0x0161, 0x203a, 0x0153, 0x9d, 0x017e, 0x0178,
    ]

    def self.named(name : String) : Char?
      TABLE[name]?
    end

    # Named reference that browsers also accept without the semicolon.
    def self.legacy(name : String) : Char?
      char = TABLE[name]?
      char && char.ord < 256 && name != "apos" ? char : nil
    end

    # Character for a numeric reference, following HTML's error handling.
    def self.numeric(code : Int64) : Char
      if code == 0 || code > 0x10ffff || 0xd800 <= code <= 0xdfff
        '\ufffd'
      elsif 0x80 <= code <= 0x9f
        C1[code - 0x80].chr
      else
        code.to_i.chr
      end
    end
  end
end
