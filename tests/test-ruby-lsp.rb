require "json"
require "open3"
require "timeout"
require "tmpdir"
require "uri"

def send_message(io, **message)
  body = JSON.generate(jsonrpc: "2.0", **message)
  io.write("Content-Length: #{body.bytesize}\r\n\r\n", body)
end

def response(io, id)
  Timeout.timeout(15, Timeout::Error, "Ruby LSP response timed out") do
    loop do
      headers = io.gets("\r\n\r\n") or raise "Ruby LSP exited before its response"
      length = headers[/^Content-Length:[ \t]*(\d+)\r$/i, 1] or raise "Missing LSP Content-Length"
      message = JSON.parse(io.read(Integer(length, 10)))
      next unless message["id"] == id
      raise "Ruby LSP error: #{message.fetch("error")}" if message["error"]
      return message.fetch("result")
    end
  end
end

def check_server(executable, version, root)
  Dir.mkdir(root)
  text = "class NixPreview\n  def example\n    1\n  end\nend\n"
  File.write(File.join(root, "example.rb"), text)
  root_uri = "file://#{URI::RFC2396_PARSER.escape(root)}"
  uri = "#{root_uri}/example.rb"
  env = {
    "HOME" => root, "XDG_CONFIG_HOME" => "#{root}/config",
    "XDG_CACHE_HOME" => "#{root}/cache", "XDG_DATA_HOME" => "#{root}/data",
    "XDG_STATE_HOME" => "#{root}/state", "GEM_HOME" => "#{root}/empty-gems",
    "GEM_PATH" => "#{root}/empty-gems"
  }
  Open3.popen2(env, executable, chdir: root) do |input, output, wait|
    input.binmode
    output.binmode
    send_message(input, id: 1, method: "initialize", params: {
      processId: Process.pid, rootUri: root_uri, capabilities: {},
      initializationOptions: { formatter: "rubocop", linters: ["rubocop"] }
    })
    initialized = response(output, 1)
    raise "Unexpected Ruby LSP version" unless initialized.dig("serverInfo", "version") == version

    send_message(input, method: "initialized", params: {})
    send_message(input, method: "textDocument/didOpen", params: {
      textDocument: { uri: uri, languageId: "ruby", version: 1, text: text }
    })
    send_message(input, id: 2, method: "textDocument/documentSymbol", params: { textDocument: { uri: uri } })
    symbols = response(output, 2)
    unless symbols.dig(0, "name") == "NixPreview" && symbols.dig(0, "children", 0, "name") == "example"
      raise "Ruby symbols failed: #{symbols.inspect}"
    end

    send_message(input, id: 3, method: "shutdown", params: nil)
    response(output, 3)
    send_message(input, method: "exit", params: nil)
    raise "Ruby LSP shutdown failed" unless wait.join(15) && wait.value.success?
  ensure
    if wait.alive?
      begin
        Process.kill("KILL", wait.pid)
      rescue Errno::ESRCH
        # The server exited between the liveness check and the signal.
      end
    end
  end
end

abort "usage: test-ruby-lsp.rb <ruby-lsp> <version>" unless ARGV.length == 2
Dir.mktmpdir("ruby-lsp-test-") do |tmp|
  %w[first second].each { |name| check_server(*ARGV, File.join(tmp, name)) }
end
puts "Ruby LSP: isolated gems, initialization and document symbols in two roots passed"
