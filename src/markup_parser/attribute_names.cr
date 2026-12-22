module MarkupParser
  # :nodoc:
  #
  # Detects duplicate attributes. Switches from scanning to a set when an
  # element has many attributes, so that parsing stays linear.
  class AttributeNames
    SCAN_LIMIT = 16

    @names : Set(String)?

    # Returns whether *name* is new. *attributes* are those collected so far.
    def add?(name : String, attributes : Array(Attribute)) : Bool
      if names = @names
        return names.add?(name)
      end
      return false if attributes.any? { |attribute| attribute.name == name }
      if attributes.size >= SCAN_LIMIT
        names = attributes.map(&.name).to_set
        names << name
        @names = names
      end
      true
    end
  end
end
