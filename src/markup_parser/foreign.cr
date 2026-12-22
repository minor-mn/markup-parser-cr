module MarkupParser
  # :nodoc:
  #
  # Tracks where SVG and MathML content starts and ends inside HTML. The parser
  # and the serializer must agree on this: `<style>` is raw text in HTML but
  # ordinary markup in SVG.
  module Foreign
    enum Context
      HTML
      SVG
      MathML
    end

    # Elements whose content is HTML again.
    SVG_INTEGRATION    = Set{"foreignobject", "desc", "title"}
    MATHML_INTEGRATION = Set{"mi", "mo", "mn", "ms", "mtext"}

    # Context an element named *name* (lowercase) itself is in.
    def self.own(parent : Context, name : String) : Context
      return parent unless parent.html?
      case name
      when "svg"  then Context::SVG
      when "math" then Context::MathML
      else             Context::HTML
      end
    end

    # Context of the children of an element.
    def self.content(own : Context, name : String) : Context
      case own
      in .html?    then own
      in .svg?     then SVG_INTEGRATION.includes?(name) ? Context::HTML : own
      in .math_ml? then MATHML_INTEGRATION.includes?(name) ? Context::HTML : own
      end
    end

    # Context *node* is placed in, derived from its ancestors.
    def self.around(node : Node) : Context
      ancestors = [] of String
      while node = node.parent
        ancestors << node.name.downcase if node.is_a?(Element)
      end
      ancestors.reverse.reduce(Context::HTML) do |context, name|
        content(own(context, name), name)
      end
    end

    private def self.by_lowercase(names : Array(String)) : Hash(String, String)
      names.to_h { |name| {name.downcase, name} }
    end

    # Mixed-case SVG names, keyed by their lowercase form.
    SVG_ELEMENTS = by_lowercase(%w(
      altGlyph altGlyphDef altGlyphItem animateColor animateMotion animateTransform clipPath
      feBlend feColorMatrix feComponentTransfer feComposite feConvolveMatrix feDiffuseLighting
      feDisplacementMap feDistantLight feDropShadow feFlood feFuncA feFuncB feFuncG feFuncR
      feGaussianBlur feImage feMerge feMergeNode feMorphology feOffset fePointLight
      feSpecularLighting feSpotLight feTile feTurbulence foreignObject glyphRef linearGradient
      radialGradient textPath
    ))
    SVG_ATTRIBUTES = by_lowercase(%w(
      attributeName attributeType baseFrequency baseProfile calcMode clipPathUnits diffuseConstant
      edgeMode filterUnits glyphRef gradientTransform gradientUnits kernelMatrix kernelUnitLength
      keyPoints keySplines keyTimes lengthAdjust limitingConeAngle markerHeight markerUnits
      markerWidth maskContentUnits maskUnits numOctaves pathLength patternContentUnits
      patternTransform patternUnits pointsAtX pointsAtY pointsAtZ preserveAlpha
      preserveAspectRatio primitiveUnits refX refY repeatCount repeatDur requiredExtensions
      requiredFeatures specularConstant specularExponent spreadMethod startOffset stdDeviation
      stitchTiles surfaceScale systemLanguage tableValues targetX targetY textLength viewBox
      viewTarget xChannelSelector yChannelSelector zoomAndPan
    ))
    MATHML_ATTRIBUTES = by_lowercase(%w(definitionURL))
  end
end
