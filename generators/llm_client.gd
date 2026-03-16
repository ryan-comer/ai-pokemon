class_name LLMClient
extends Node

signal generation_completed(response: Dictionary)
signal generation_failed(error_message: String)
signal generation_cancelled()
signal chunk_received(chunk: String)

enum Purpose { GENERATION, GAME_LOGIC, DIALOGUE }

@export var current_purpose: Purpose = Purpose.GENERATION

@export var gemini_api_key: String = ""
@export var model_name: String = "gemini-2.5-flash"

var _http_client: HTTPClient
var _is_requesting := false
var _response_body: PackedByteArray
var _request_url := ""
var _request_headers := PackedStringArray()
var _request_payload := ""
var _request_sent := false
var _stream_buffer := ""
var _content_buffer := ""
var _is_json_request := true
var _is_openai_request := false
var _thinking_buffer := ""
var _request_start_time := 0.0
var _request_timeout := 600.0 # 5 minutes

# Retry state
var _retry_count: int = 0
var _max_retries: int = 5
var _last_prompt: String = ""
var _last_schema: Dictionary = {}

func _ready():
	_http_client = HTTPClient.new()
	set_process(false)

func generate_json(prompt: String, schema: Dictionary) -> void:
	_is_json_request = true
	_retry_count = 0
	_last_prompt = prompt
	_last_schema = schema
	_begin_request(prompt, schema)

func generate_text(prompt: String) -> void:
	_is_json_request = false
	_retry_count = 0
	_last_prompt = prompt
	_last_schema = {}
	_begin_request(prompt, {})

func cancel_request() -> void:
	if not _is_requesting:
		return
	print("\n[LLMClient] *** REQUEST CANCELLED BY USER ***")

	# Dump everything we've captured so far from the live stream
	var debug_text = "=== CANCELLED ===\n"
	if not _thinking_buffer.is_empty():
		debug_text += "\n=== REASONING/THINKING TOKENS ===\n" + _thinking_buffer + "\n"
	if not _content_buffer.is_empty():
		debug_text += "\n=== CONTENT OUTPUT ===\n" + _content_buffer + "\n"
	if _content_buffer.is_empty() and _thinking_buffer.is_empty():
		debug_text += "\n(No content or reasoning tokens received yet)\n"
	# Also dump the raw response bytes in case the parsed buffers missed anything
	var raw = _response_body.get_string_from_utf8()
	if not raw.is_empty():
		debug_text += "\n=== RAW RESPONSE ===\n" + raw + "\n"
	_save_debug_output(debug_text, true)

	_is_requesting = false
	set_process(false)
	_http_client.close()
	generation_cancelled.emit()
	print("[LLMClient] Request cancelled. Partial output saved to debug file.")
	print("[LLMClient] =========================================\n")

func resume_last_request() -> void:
	if _is_requesting:
		generation_failed.emit("Already requesting.")
		return
	if _last_prompt.is_empty():
		generation_failed.emit("No previous request to resume.")
		return
	print("\n[LLMClient] *** RESUMING LAST REQUEST ***")
	_retry_count = 0
	_begin_request(_last_prompt, _last_schema)

func _begin_request(prompt: String, schema: Dictionary) -> void:
	if _is_requesting:
		generation_failed.emit("Already requesting.")
		return

	_is_requesting = true
	_request_sent = false
	_response_body.clear()
	_stream_buffer = ""
	_content_buffer = ""
	_thinking_buffer = ""
	_is_openai_request = false
	_request_start_time = Time.get_ticks_msec() / 1000.0

	if get_node_or_null("/root/SettingsManager"):
		var key = SettingsManager.get_setting("api", "gemini_key", "")
		if not key.is_empty():
			gemini_api_key = key

		var prefix = "gen"
		if current_purpose == Purpose.GAME_LOGIC:
			prefix = "logic"
		elif current_purpose == Purpose.DIALOGUE:
			prefix = "dialogue"

		var m_name = SettingsManager.get_setting("api", prefix + "_model", "")
		if not m_name.is_empty():
			model_name = m_name

	print("\n[LLMClient] =========================================")
	if _retry_count > 0:
		print("[LLMClient] RETRY %d/%d..." % [_retry_count, _max_retries])
	print("[LLMClient] Starting generation request...")
	print("[LLMClient] Model: ", model_name)
	print("[LLMClient] Mode: ", "JSON" if _is_json_request else "TEXT")

	var host := ""
	var port := 443
	var use_tls := true

	if model_name == "Local OpenAI":
		_is_openai_request = true
		var local_url = SettingsManager.get_setting("api", "local_openai_url", "")
		if local_url.is_empty():
			generation_failed.emit("Local OpenAI URL is not set. Check Settings.")
			_is_requesting = false
			return

		# Parse the URL
		var url_parts = _parse_url(local_url)
		host = url_parts.host
		port = url_parts.port
		use_tls = url_parts.use_tls

		_request_url = "/v1/chat/completions"

		var local_model = SettingsManager.get_setting("api", "local_openai_model", "")
		if local_model.is_empty():
			local_model = "default"

		var openai_prompt = prompt
		var system_content = ""
		if _is_json_request:
			system_content = "You are a JSON generator. Output only valid JSON. No explanation, no markdown, no preamble. Start with { and end with }. You must output valid JSON. You are strictly forbidden from using single quotes (') for keys or string values. You must use double quotes (\"). Do not output excessive newlines — use at most one newline where needed. Never output long sequences of blank lines. CRITICAL: Every string value in the JSON must be clean final text. Never put reasoning, thinking, self-corrections, or commentary inside JSON string values."
			if not schema.is_empty():
				openai_prompt += "\n\n" + _schema_to_prompt_text(schema)
		else:
			system_content = "You are a helpful assistant. Respond naturally in plain text. Do not output JSON unless explicitly asked. Do not wrap your response in code blocks or markdown."

		var payload = {
			"model": local_model,
			"messages": [
				{"role": "system", "content": system_content},
				{"role": "user", "content": openai_prompt}
			],
			"stream": true
		}

		if _is_json_request:
			if not schema.is_empty():
				var converted = _convert_schema_to_json_schema(schema)
				payload["response_format"] = {
					"type": "json_schema",
					"json_schema": {
						"name": "response",
						"schema": converted
					}
				}
			else:
				payload["response_format"] = {"type": "json_object"}

		_request_headers = PackedStringArray(["Content-Type: application/json"])
		_request_payload = JSON.stringify(payload)

		print("[LLMClient] Using Local OpenAI at: ", host, ":", port)
	else:
		host = "generativelanguage.googleapis.com"
		port = 443
		use_tls = true

		if gemini_api_key.is_empty():
			generation_failed.emit("Gemini API key is missing.")
			_is_requesting = false
			return

		_request_url = "/v1beta/models/%s:streamGenerateContent?alt=sse&key=%s" % [model_name, gemini_api_key]

		var gemini_prompt = prompt
		if _is_json_request:
			gemini_prompt += "\n\nYou must output valid JSON. You are strictly forbidden from using single quotes (') for keys or string values. You must use double quotes (\"). Do not output excessive newlines — use at most one newline where needed. Never output long sequences of blank lines."
			if not schema.is_empty():
				gemini_prompt += "\n\n" + _schema_to_prompt_text(schema)

		var payload = {
			"contents": [{
				"parts": [{"text": gemini_prompt}]
			}]
		}

		if _is_json_request:
			payload["generationConfig"] = {
				"response_mime_type": "application/json",
				"response_schema": schema
			}

		_request_headers = PackedStringArray(["Content-Type: application/json"])
		_request_payload = JSON.stringify(payload)

	_save_debug_input(_request_payload)
	print("[LLMClient] Connecting to Host: ", host, ":", port)
	var tls_opts = TLSOptions.client() if use_tls else null
	var err = _http_client.connect_to_host(host, port, tls_opts)
	if err != OK:
		print("[LLMClient] Failed to connect!")
		_is_requesting = false
		_handle_failure("Failed to connect to host.")
		return

	set_process(true)

func _process(_delta):
	if not _is_requesting:
		set_process(false)
		return

	# Check for timeout
	var elapsed = (Time.get_ticks_msec() / 1000.0) - _request_start_time
	if elapsed >= _request_timeout:
		print("\n[LLMClient] *** REQUEST TIMED OUT after %.0f seconds ***" % elapsed)
		_is_requesting = false
		set_process(false)
		_http_client.close()
		_print_and_save_response(_content_buffer if not _content_buffer.is_empty() else "(timed out — no content)", true)
		_handle_failure("Request timed out after 5 minutes.")
		return

	_http_client.poll()
	var status = _http_client.get_status()

	if status == HTTPClient.STATUS_DISCONNECTED:
		print("\n[LLMClient] Disconnected unexpectedly.")
		_finish_request(false)
		return

	elif status == HTTPClient.STATUS_RESOLVING or status == HTTPClient.STATUS_REQUESTING or status == HTTPClient.STATUS_CONNECTING:
		return

	elif status == HTTPClient.STATUS_CONNECTED:
		if not _request_sent:
			print("[LLMClient] Connected. Sending streaming request...")
			var err = _http_client.request(HTTPClient.METHOD_POST, _request_url, _request_headers, _request_payload)
			if err != OK:
				print("\n[LLMClient] Request failed to send.")
				_finish_request(false)
			_request_sent = true
			print("[LLMClient] Listening to incoming stream...\n---\n")
		else:
			# Connected again means response finished reading
			print("\n---\n[LLMClient] Stream reading complete.")
			_finish_request(true)

	elif status == HTTPClient.STATUS_BODY:
		while _http_client.get_status() == HTTPClient.STATUS_BODY:
			_http_client.poll()
			var chunk = _http_client.read_response_body_chunk()
			if chunk.size() == 0:
				break
			_response_body.append_array(chunk)
			var text = chunk.get_string_from_utf8()
			# Print the live text stream as requested
			_stream_buffer += text
			if _is_openai_request:
				_process_openai_stream_buffer()
			else:
				_process_stream_buffer()

func _process_stream_buffer():
	var lines = _stream_buffer.split("\n")
	_stream_buffer = lines[lines.size() - 1]

	for i in range(lines.size() - 1):
		var line = lines[i].strip_edges()
		if line.is_empty():
			continue

		var parsed_text = ""
		if line.begins_with("data: "):
			var json_str = line.substr(6)
			if json_str == '""' or json_str == "null": continue
			var json = JSON.new()
			if json.parse(json_str) == OK:
				var d = json.data
				if typeof(d) == TYPE_DICTIONARY and d.has("candidates") and d.candidates.size() > 0:
					var cand = d.candidates[0]
					if cand.has("content") and cand.content.has("parts") and cand.content.parts.size() > 0:
						parsed_text = str(cand.content.parts[0].get("text", ""))

		if parsed_text != "":
			_content_buffer += parsed_text
			chunk_received.emit(parsed_text)

func _process_openai_stream_buffer():
	var lines = _stream_buffer.split("\n")
	_stream_buffer = lines[lines.size() - 1]

	for i in range(lines.size() - 1):
		var line = lines[i].strip_edges()
		if line.is_empty() or line == "data: [DONE]":
			continue

		var parsed_text = ""
		if line.begins_with("data: "):
			var json_str = line.substr(6)
			var json = JSON.new()
			if json.parse(json_str) == OK:
				var d = json.data
				if typeof(d) == TYPE_DICTIONARY and d.has("choices") and d.choices.size() > 0:
					var delta = d.choices[0].get("delta", {})
					parsed_text = str(delta.get("content", ""))
					# Capture thinking/reasoning tokens from thinking models
					var reasoning = str(delta.get("reasoning", ""))
					if reasoning != "":
						_thinking_buffer += reasoning

		if parsed_text != "":
			_content_buffer += parsed_text
			chunk_received.emit(parsed_text)

func _finish_request(success: bool):
	_is_requesting = false
	set_process(false)
	_http_client.close()

	var raw_response = _response_body.get_string_from_utf8()

	# Parse whatever we have — works on both complete and partial (timed-out) responses
	var output_text = ""
	if _is_openai_request:
		output_text = _parse_openai_response(raw_response)
	elif "data: " in raw_response:
		var lines = raw_response.split("\n")
		for line in lines:
			if line.begins_with("data: "):
				var json_str = line.substr(6)
				var json = JSON.new()
				if json.parse(json_str) == OK:
					var d = json.data
					if typeof(d) == TYPE_DICTIONARY and d.has("candidates") and d.candidates.size() > 0:
						var cand = d.candidates[0]
						if cand.has("content") and cand.content.has("parts") and cand.content.parts.size() > 0:
							output_text += cand.content.parts[0].text
	else: # Fallback to blocking response or API Error
		var json = JSON.new()
		if json.parse(raw_response) == OK:
			var d = json.data
			if typeof(d) == TYPE_DICTIONARY and d.has("candidates") and d.candidates.size() > 0:
				output_text = d.candidates[0].content.parts[0].text
			elif typeof(d) == TYPE_DICTIONARY and d.has("error"):
				var msg = str(d.error.get("message", "Unknown"))
				print("[LLMClient] Gemini API Error: ", msg)
				_print_and_save_response(output_text, true)
				_handle_failure("API Error: " + msg)
				return

	if not success:
		print("\n---\n[LLMClient] REQUEST FAILED — partial response text:")
		print(output_text if not output_text.is_empty() else "(no output extracted)")
		if not _thinking_buffer.is_empty():
			print("\n[LLMClient] Reasoning tokens captured:")
			print(_thinking_buffer)
		print("---\n")
		_print_and_save_response(output_text, true)
		_handle_failure("HTTP Request Failed/Disconnected.")
		return

	_print_and_save_response(output_text, false)

	if not _is_json_request:
		print("[LLMClient] Successfully finished streaming text target.")
		print("[LLMClient] =========================================\n")
		generation_completed.emit({"text": output_text})
		return

	# Try parsing raw first, then sanitized
	var final_json = JSON.new()
	if final_json.parse(output_text) == OK:
		print("[LLMClient] Successfully compiled and parsed streaming JSON target.")
		print("[LLMClient] =========================================\n")
		generation_completed.emit(final_json.data)
	else:
		print("[LLMClient] Raw JSON parse failed. Attempting sanitization...")
		var sanitized = _sanitize_json(output_text)
		var retry_json = JSON.new()
		if retry_json.parse(sanitized) == OK:
			print("[LLMClient] Sanitized JSON parsed successfully.")
			print("[LLMClient] =========================================\n")
			generation_completed.emit(retry_json.data)
		else:
			print("[LLMClient] Failed to parse JSON even after sanitization.")
			print("[LLMClient] Parse error: ", retry_json.get_error_message(), " at line ", retry_json.get_error_line())
			print("[LLMClient] Reconstructed string was: ", output_text.substr(0, 500), "...")
			_print_and_save_response(output_text, true)
			_handle_failure("Failed to parse the final JSON object.")

func _print_and_save_response(output_text: String, is_failure: bool):
	var debug_text = output_text
	if not _thinking_buffer.is_empty():
		debug_text += "\n\n=== REASONING ===\n" + _thinking_buffer
	_save_debug_output(debug_text, is_failure)

func _handle_failure(error_msg: String):
	_retry_count += 1
	if _retry_count <= _max_retries:
		print("[LLMClient] %s — retrying (%d/%d)..." % [error_msg, _retry_count, _max_retries])
		_begin_request(_last_prompt, _last_schema)
	else:
		print("[LLMClient] %s — all %d retries exhausted." % [error_msg, _max_retries])
		generation_failed.emit(error_msg)

func _parse_openai_response(response_text: String) -> String:
	var output = ""
	var lines = response_text.split("\n")
	for line in lines:
		line = line.strip_edges()
		if line.is_empty() or line == "data: [DONE]":
			continue
		if line.begins_with("data: "):
			var json_str = line.substr(6)
			var json = JSON.new()
			if json.parse(json_str) == OK:
				var d = json.data
				if typeof(d) == TYPE_DICTIONARY and d.has("choices") and d.choices.size() > 0:
					var delta = d.choices[0].get("delta", {})
					var content = str(delta.get("content", ""))
					if content != "":
						output += content
					# Capture thinking/reasoning tokens
					var reasoning = str(delta.get("reasoning", ""))
					if reasoning != "":
						_thinking_buffer += reasoning
					# Also check non-streaming "message" field
					var message = d.choices[0].get("message", {})
					var msg_content = str(message.get("content", ""))
					if msg_content != "":
						output += msg_content
					var msg_reasoning = str(message.get("reasoning", ""))
					if msg_reasoning != "":
						_thinking_buffer += msg_reasoning
	# Also handle non-SSE JSON responses (non-streaming fallback)
	if output.is_empty():
		var json = JSON.new()
		if json.parse(response_text) == OK:
			var d = json.data
			if typeof(d) == TYPE_DICTIONARY and d.has("choices") and d.choices.size() > 0:
				var message = d.choices[0].get("message", {})
				output = str(message.get("content", ""))
				var msg_reasoning = str(message.get("reasoning", ""))
				if msg_reasoning != "":
					_thinking_buffer += msg_reasoning
			elif typeof(d) == TYPE_DICTIONARY and d.has("error"):
				var msg = str(d.error.get("message", "Unknown"))
				print("[LLMClient] OpenAI API Error: ", msg)
	return output

func _schema_to_prompt_text(schema: Dictionary, indent: int = 0) -> String:
	var text = ""
	var prefix = "  ".repeat(indent)
	var type_str = _normalize_type(str(schema.get("type", "object")))

	if indent == 0:
		text += "\nRequired JSON structure:\n"

	if type_str == "object":
		var props = schema.get("properties", {})
		var required_fields = schema.get("required", [])
		for key in props.keys():
			var prop = props[key]
			var ptype = _normalize_type(str(prop.get("type", "string")))
			var desc = prop.get("description", "")
			var req_marker = " (REQUIRED)" if key in required_fields else ""

			if ptype == "object":
				text += prefix + "- \"%s\": object%s" % [key, req_marker]
				if desc != "":
					text += " — %s" % desc
				text += "\n"
				text += _schema_to_prompt_text(prop, indent + 1)
			elif ptype == "array":
				var items = prop.get("items", {})
				var item_type = _normalize_type(str(items.get("type", "string")))
				text += prefix + "- \"%s\": array of %s%s" % [key, item_type, req_marker]
				if desc != "":
					text += " — %s" % desc
				text += "\n"
				if item_type == "object":
					text += _schema_to_prompt_text(items, indent + 1)
			else:
				text += prefix + "- \"%s\": %s%s" % [key, ptype, req_marker]
				if desc != "":
					text += " — %s" % desc
				text += "\n"

	return text

func _sanitize_json(text: String) -> String:
	var s = text.strip_edges()

	# Strip markdown code fences if present
	if s.begins_with("```"):
		var first_newline = s.find("\n")
		if first_newline != -1:
			s = s.substr(first_newline + 1)
		if s.ends_with("```"):
			s = s.substr(0, s.length() - 3).strip_edges()

	# Collapse excessive newlines (3+ consecutive) down to single newline
	while s.find("\n\n\n") != -1:
		s = s.replace("\n\n\n", "\n")

	# Remove trailing commas before } or ] (common LLM mistake)
	var regex = RegEx.new()
	regex.compile(",\\s*([\\]\\}])")
	s = regex.sub(s, "$1", true)

	# Try to find the outermost JSON object if there's garbage before/after
	var first_brace = s.find("{")
	var last_brace = s.rfind("}")
	if first_brace != -1 and last_brace != -1 and last_brace > first_brace:
		s = s.substr(first_brace, last_brace - first_brace + 1)

	return s

func _normalize_type(type_str: String) -> String:
	match type_str.to_upper():
		"STRING": return "string"
		"INTEGER": return "integer"
		"NUMBER": return "number"
		"BOOLEAN": return "boolean"
		"ARRAY": return "array"
		"OBJECT": return "object"
		_: return type_str.to_lower()

func _convert_schema_to_json_schema(schema: Dictionary) -> Dictionary:
	var result = {}
	if schema.has("type"):
		result["type"] = _normalize_type(str(schema["type"]))

	if schema.has("description"):
		result["description"] = schema["description"]

	if schema.has("properties"):
		result["properties"] = {}
		for key in schema["properties"].keys():
			result["properties"][key] = _convert_schema_to_json_schema(schema["properties"][key])

	if schema.has("required"):
		result["required"] = schema["required"]

	if schema.has("items"):
		result["items"] = _convert_schema_to_json_schema(schema["items"])

	if schema.has("enum"):
		result["enum"] = schema["enum"]

	return result

func _parse_url(url: String) -> Dictionary:
	var result = {"host": "localhost", "port": 8080, "use_tls": false}

	var work = url.strip_edges()
	if work.begins_with("https://"):
		result.use_tls = true
		result.port = 443
		work = work.substr(8)
	elif work.begins_with("http://"):
		result.use_tls = false
		result.port = 80
		work = work.substr(7)

	# Remove trailing path
	var slash_idx = work.find("/")
	if slash_idx != -1:
		work = work.substr(0, slash_idx)

	# Parse host:port
	var colon_idx = work.rfind(":")
	if colon_idx != -1:
		result.host = work.substr(0, colon_idx)
		result.port = work.substr(colon_idx + 1).to_int()
	else:
		result.host = work

	return result

func _save_debug_input(text: String):
	var dir = DirAccess.open("user://")
	if not dir.dir_exists("debug"):
		dir.make_dir("debug")

	var timestamp = Time.get_datetime_string_from_system().validate_node_name()
	var provider = "openai" if _is_openai_request else "gemini"
	var filename = "user://debug/llm_input_%s_%s.json" % [provider, timestamp]

	var file = FileAccess.open(filename, FileAccess.WRITE)
	if file:
		file.store_string(text)
		file.close()
		print("[LLMClient] Saved raw input to: ", filename)

func _save_debug_output(text: String, is_failure: bool = false):
	var dir = DirAccess.open("user://")
	if not dir.dir_exists("debug"):
		dir.make_dir("debug")

	var timestamp = Time.get_datetime_string_from_system().validate_node_name()
	var provider = "openai" if _is_openai_request else "gemini"
	var suffix = "_FAILED" if is_failure else ""
	var filename = "user://debug/llm_output_%s_%s%s.json" % [provider, timestamp, suffix]

	var file = FileAccess.open(filename, FileAccess.WRITE)
	if file:
		file.store_string(text)
		file.close()
		print("[LLMClient] Saved raw output to: ", filename)
