# typed: strict

# Copyright (c) 2026 Vitalii Lazebnyi
module URI
  # In the uri gem since 0.12.0 (Ruby 3.2); missing from the signatures Sorbet ships.
  sig { params(str: String, enc: Encoding).returns(String) }
  def self.decode_uri_component(str, enc = Encoding::UTF_8); end
end
