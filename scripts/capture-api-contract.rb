#!/usr/bin/env ruby
# Capture the pre-migration contract before replacing its YAML source.
require 'yaml'
require 'json'
require 'digest'

path = ARGV.fetch(0)
spec = YAML.load_file(path)
methods = %w[get put post delete options head patch trace]
operations = spec.fetch('paths').flat_map do |route, item|
  item.filter_map do |method, operation|
    next unless methods.include?(method)
    {
      'operationId' => operation.fetch('operationId'),
      'method' => method.upcase,
      'path' => route,
      'security' => operation.fetch('security', spec.fetch('security', [])),
      'parameters' => item.fetch('parameters', []) + operation.fetch('parameters', []),
      'requestBody' => operation['requestBody'],
      'responses' => operation.fetch('responses')
    }
  end
end
abort 'Duplicate operation IDs' unless operations.map { |o| o.fetch('operationId') }.uniq.length == operations.length
puts JSON.pretty_generate({
  'source' => path,
  'sha256' => Digest::SHA256.file(path).hexdigest,
  'operations' => operations.sort_by { |o| o.fetch('operationId') },
  'components' => spec.fetch('components')
})
