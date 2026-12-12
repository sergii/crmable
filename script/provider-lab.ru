# frozen_string_literal: true

# Dedicated disposable Rack entrypoint. Do not expose the Rails login app.
require_relative "../config/environment"
require "stringio"

app = ScimAcceptance.new
lock = Mutex.new
window = Process.clock_gettime(Process::CLOCK_MONOTONIC)
count = 0
root = "/scim/v2"
run lambda { |env|
  path = env.fetch("PATH_INFO", "")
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

  # The only origin listener is loopback; no session middleware or access logs.
  status, headers, body = app.call(env.merge("SCRIPT_NAME" => root, "PATH_INFO" => path.delete_prefix(root)))
  kind = case path.delete_prefix(root)
  when %r{\A/Users(?:/|\z)} then "Users"
  when %r{\A/Groups(?:/|\z)} then "Groups"
  else "Other"
  end
  method = %w[GET POST PUT PATCH DELETE].include?(env["REQUEST_METHOD"]) ? env["REQUEST_METHOD"] : "Other"
  lock.synchronize do
    File.open(ENV.fetch("LAB_EVIDENCE") + "/http.jsonl", "a") do |file|
      file.puts JSON.generate(method: method, resource: kind, status: status)
    end
  end
  [status, headers, body]
}
