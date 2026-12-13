# frozen_string_literal: true

# Dedicated disposable Rack entrypoint. Do not expose the Rails login app.
require_relative "../config/environment"
require "stringio"
require_relative "scim-lab-diagnostics"

app = ScimAcceptance.new
lock = Mutex.new
window = Process.clock_gettime(Process::CLOCK_MONOTONIC)
count = 0
root = "/scim/v2"
render = ENV["CRMABLE_RENDER_LAB"] == "1"
allowed_hosts = [ENV["CRMABLE_PUBLIC_HOST"], ENV["RENDER_EXTERNAL_HOSTNAME"]].compact.freeze
run lambda { |env|
  path = env.fetch("PATH_INFO", "")
  if render
    host = env.fetch("HTTP_HOST", "").downcase.sub(/:\d+\z/, "")
    unless allowed_hosts.include?(host)
      next [404, { "content-type" => "text/plain", "cache-control" => "no-store" }, ["Not found"]]
    end
    if path == "/up" && env["REQUEST_METHOD"] == "GET"
      healthy = begin
        ActiveRecord::Base.connection_pool.with_connection { |db| db.select_value("SELECT 1").to_i == 1 }
      rescue StandardError
        false
      end
      next [healthy ? 200 : 503, { "content-type" => "text/plain", "cache-control" => "no-store" }, [healthy ? "OK" : "Unavailable"]]
    end
  end
  unless path == root || path.start_with?(root + "/")
    next [404, { "content-type" => "text/plain", "cache-control" => "no-store" }, ["Not found"]]
  end

  allowed = lock.synchronize do
    now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    if now - window >= 60
      window, count = now, 0
    end
    count += 1
    count <= 300
  end
  unless allowed
    next [429, { "content-type" => "text/plain", "cache-control" => "no-store" }, ["Rate limited"]]
  end
  if env.fetch("QUERY_STRING", "").bytesize > 8192 || env.fetch("CONTENT_LENGTH", "").to_i > 131072
    next [413, { "content-type" => "text/plain", "cache-control" => "no-store" }, ["Request too large"]]
  end

  # No Rails session middleware or raw access logs.
  diagnostic_operation = if env["REQUEST_METHOD"] == "POST" && path == root + "/Users"
    :create
  elsif env["REQUEST_METHOD"] == "PUT" && %r{\A/scim/v2/Users/[A-Za-z0-9_.~-]+\z}.match?(path)
    :replace
  elsif env["REQUEST_METHOD"] == "PATCH" && %r{\A/scim/v2/Groups/[A-Za-z0-9_.~-]+\z}.match?(path)
    :group_patch
  end
  capture = if render && ENV["CRMABLE_SCIM_DIAGNOSTICS"] == "1" && diagnostic_operation && env["rack.input"]
    ScimLabDiagnostics::Input.new(env["rack.input"])
  end
  forwarded = env.merge("SCRIPT_NAME" => root, "PATH_INFO" => path.delete_prefix(root))
  forwarded["rack.input"] = capture if capture
  status, headers, body = app.call(forwarded)
  if capture && status == 400
    lock.synchronize { $stdout.puts(JSON.generate(ScimLabDiagnostics.record(capture, body, operation: diagnostic_operation))) }
  end
  kind = case path.delete_prefix(root)
  when %r{\A/Users(?:/|\z)} then "Users"
  when %r{\A/Groups(?:/|\z)} then "Groups"
  else "Other"
  end
  method = %w[GET POST PUT PATCH DELETE].include?(env["REQUEST_METHOD"]) ? env["REQUEST_METHOD"] : "Other"
  lock.synchronize do
    evidence = JSON.generate(method: method, resource: kind, status: status)
    if render
      $stdout.puts(evidence)
    else
      File.open(ENV.fetch("LAB_EVIDENCE") + "/http.jsonl", "a") { |file| file.puts evidence }
    end
  end
  [status, headers, body]
}
