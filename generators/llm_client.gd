class_name LLMClient
extends Node

signal generation_completed(response: Dictionary)
signal generation_failed(error_message: String)
signal chunk_received(chunk: String)

enum Purpose { GENERATION, GAME_LOGIC, DIALOGUE }

@export var current_purpose: Purpose = Purpose.GENERATION

@export var gemini_api_key: String = ""
@export var model_name: String = "gemini-2.5-flash"

var _http_client: HTTPClient
var _is_requesting := false
var _is_local_openai := false
var _response_body: PackedByteArray
var _request_url := ""
var _request_headers := PackedStringArray()
var _request_payload := ""
var _request_sent := false
var _stream_buffer := ""
var _is_json_request := true
var _timeout_timer: float = 0.0
var _last_data_time: float = 0.0
const REQUEST_TIMEOUT := 300.0  # 5 minutes total timeout (local models are slower)
const STALL_TIMEOUT := 120.0   # 2 minutes without data = stalled (local models need more time)

func _ready():
	_http_client = HTTPClient.new()
	set_process(false)

func generate_json(prompt: String, schema: Dictionary) -> void:
	_is_json_request = true
	_begin_request(prompt, schema)

func generate_text(prompt: String) -> void:
	_is_json_request = false
	_begin_request(prompt, {})

func _begin_request(prompt: String, schema: Dictionary) -> void:
	if _is_requesting:
		generation_failed.emit("Already requesting.")
		return
		
	_is_requesting = true
	_request_sent = false
	_response_body.clear()
	_stream_buffer = ""
	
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
	
	_is_local_openai = (model_name == "Local OpenAI")

	print("\n[LLMClient] =========================================")
	print("[LLMClient] Starting generation request...")
	print("[LLMClient] Model: ", model_name)
	print("[LLMClient] Mode: ", "JSON" if _is_json_request else "TEXT")
	print("[LLMClient] Backend: ", "Local OpenAI" if _is_local_openai else "Gemini")

	var host := ""
	var port := 443
	var use_tls := true

	if _is_local_openai:
		host = SettingsManager.get_setting("api", "local_openai_host", "127.0.0.1") if get_node_or_null("/root/SettingsManager") else "127.0.0.1"
		port = int(SettingsManager.get_setting("api", "local_openai_port", 1234)) if get_node_or_null("/root/SettingsManager") else 1234
		use_tls = false
		_request_url = "/v1/chat/completions"
		var local_model = SettingsManager.get_setting("api", "local_openai_model", "") if get_node_or_null("/root/SettingsManager") else ""

		var payload = _build_openai_payload(prompt, schema, local_model)
		_request_headers = PackedStringArray(["Content-Type: application/json"])
		_request_payload = JSON.stringify(payload)
	else:
		host = "generativelanguage.googleapis.com"
		port = 443
		use_tls = true

		if gemini_api_key.is_empty():
			generation_failed.emit("Gemini API key is missing.")
			_is_requesting = false
			return

		_request_url = "/v1beta/models/%s:streamGenerateContent?alt=sse&key=%s" % [model_name, gemini_api_key]

		var payload = {
			"contents": [{
				"parts": [{"text": prompt}]
			}]
		}

		if _is_json_request:
			payload["generationConfig"] = {
				"response_mime_type": "application/json",
				"response_schema": schema,
				"maxOutputTokens": 65536,
				"thinkingConfig": {
					"thinkingBudget": 2048
				}
			}
		else:
			payload["generationConfig"] = {
				"maxOutputTokens": 16384,
				"thinkingConfig": {
					"thinkingBudget": 4096
				}
			}

		_request_headers = PackedStringArray(["Content-Type: application/json"])
		_request_payload = JSON.stringify(payload)

	_timeout_timer = 0.0
	_last_data_time = 0.0

	print("[LLMClient] Connecting to Host: ", host, ":", port)
	var tls_opts = TLSOptions.client() if use_tls else null
	var err = _http_client.connect_to_host(host, port, tls_opts)
	if err != OK:
		print("[LLMClient] Failed to connect!")
		generation_failed.emit("Failed to connect to host.")
		_is_requesting = false
		return
		
	set_process(true)

func _process(_delta):
	if not _is_requesting:
		set_process(false)
		return

	_timeout_timer += _delta
	_last_data_time += _delta

	if _timeout_timer > REQUEST_TIMEOUT:
		print("\n[LLMClient] Request timed out after %.0f seconds." % REQUEST_TIMEOUT)
		_finish_request(false)
		return

	if _request_sent and _last_data_time > STALL_TIMEOUT:
		print("\n[LLMClient] Request stalled — no data received for %.0f seconds." % STALL_TIMEOUT)
		_finish_request(false)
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
			_last_data_time = 0.0  # Reset stall timer on data received
			_response_body.append_array(chunk)
			var text = chunk.get_string_from_utf8()
			# Print the live text stream as requested
			print(text)
			_stream_buffer += text
			_process_stream_buffer()

func _build_openai_payload(prompt: String, schema: Dictionary, local_model: String) -> Dictionary:
	var system_msg = "You are a level designer. Output valid JSON only. No explanation, no markdown fences, no commentary."
	if _is_json_request:
		system_msg += " Respond with a single JSON object matching the requested schema."

	var payload = {
		"messages": [
			{"role": "system", "content": system_msg},
			{"role": "user", "content": prompt}
		],
		"stream": true,
		"temperature": 0.7,
		"chat_template_kwargs": {"thinking": {"type": "enabled", "budget_tokens": 10000}}
	}

	if not local_model.is_empty():
		payload["model"] = local_model

	if _is_json_request:
		payload["response_format"] = {"type": "json_object"}

	return payload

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
			if json_str == "[DONE]" or json_str == '""' or json_str == "null":
				continue
			var json = JSON.new()
			if json.parse(json_str) == OK:
				var d = json.data
				if _is_local_openai:
					# OpenAI SSE format: choices[0].delta.content
					# Also capture reasoning_content (DeepSeek, Qwen, etc.)
					if typeof(d) == TYPE_DICTIONARY and d.has("choices") and d.choices.size() > 0:
						var delta = d.choices[0].get("delta", {})
						var content = delta.get("content", null)
						if content != null and str(content) != "":
							parsed_text = str(content)
						# Reasoning tokens keep the stall timer alive even if no content yet
						var reasoning = delta.get("reasoning", delta.get("reasoning_content", delta.get("thinking", null)))
						if reasoning != null and str(reasoning) != "":
							_last_data_time = 0.0  # Don't stall while model is thinking
				else:
					# Gemini SSE format: candidates[0].content.parts[0].text
					if typeof(d) == TYPE_DICTIONARY and d.has("candidates") and d.candidates.size() > 0:
						var cand = d.candidates[0]
						if cand.has("content") and cand.content.has("parts") and cand.content.parts.size() > 0:
							parsed_text = str(cand.content.parts[0].get("text", ""))

		if parsed_text != "":
			chunk_received.emit(parsed_text)

## Parses a raw SSE response string into output text and reasoning text.
## Works on both complete and partial (e.g. timed-out) response bodies.
func _parse_sse_response(response_text: String) -> Array:
	var output_text := ""
	var reasoning_text := ""

	if "data: " in response_text:
		for line in response_text.split("\n"):
			if not line.begins_with("data: "):
				continue
			var json_str = line.substr(6).strip_edges()
			if json_str == "[DONE]" or json_str == '""' or json_str == "null":
				continue
			var json = JSON.new()
			if json.parse(json_str) != OK:
				continue
			var d = json.data
			if _is_local_openai:
				if typeof(d) == TYPE_DICTIONARY and d.has("choices") and d.choices.size() > 0:
					var delta = d.choices[0].get("delta", {})
					var content = delta.get("content", null)
					if content != null and str(content) != "":
						output_text += str(content)
					var reasoning = delta.get("reasoning", delta.get("reasoning_content", delta.get("thinking", null)))
					if reasoning != null and str(reasoning) != "":
						reasoning_text += str(reasoning)
			else:
				if typeof(d) == TYPE_DICTIONARY and d.has("candidates") and d.candidates.size() > 0:
					var cand = d.candidates[0]
					if cand.has("content") and cand.content.has("parts") and cand.content.parts.size() > 0:
						output_text += str(cand.content.parts[0].get("text", ""))
	else:
		# Non-streaming fallback
		var json = JSON.new()
		if json.parse(response_text) == OK:
			var d = json.data
			if _is_local_openai:
				if typeof(d) == TYPE_DICTIONARY and d.has("choices") and d.choices.size() > 0:
					var msg_data = d.choices[0].get("message", {})
					output_text = str(msg_data.get("content", ""))
					var r = msg_data.get("reasoning", msg_data.get("reasoning_content", msg_data.get("thinking", null)))
					if r != null:
						reasoning_text = str(r)
			else:
				if typeof(d) == TYPE_DICTIONARY and d.has("candidates") and d.candidates.size() > 0:
					output_text = str(d.candidates[0].content.parts[0].text)

	return [output_text, reasoning_text]

func _finish_request(success: bool):
	_is_requesting = false
	set_process(false)
	_http_client.close()

	var response_text = _response_body.get_string_from_utf8()
	var parsed = _parse_sse_response(response_text)
	var output_text: String = parsed[0]
	var reasoning_text: String = parsed[1]

	if not success:
		_save_debug_output(output_text, reasoning_text, "FAILED")
		generation_failed.emit("HTTP Request Failed/Disconnected.")
		return

	# Check for API-level errors in non-streaming responses
	if not "data: " in response_text and output_text.is_empty():
		var json = JSON.new()
		if json.parse(response_text) == OK:
			var d = json.data
			if typeof(d) == TYPE_DICTIONARY and d.has("error"):
				var msg = str(d.error.get("message", "Unknown"))
				print("[LLMClient] API Error: ", msg)
				_save_debug_output(response_text, "", "API_ERROR")
				generation_failed.emit("API Error: " + msg)
				return

	if not _is_json_request:
		_save_debug_output(output_text, reasoning_text, "OK")
		print("[LLMClient] Successfully finished streaming text target.")
		print("[LLMClient] =========================================\n")
		generation_completed.emit({"text": output_text})
		return

	var final_json = JSON.new()
	if final_json.parse(output_text) == OK:
		_save_debug_output(output_text, reasoning_text, "OK")
		print("[LLMClient] Successfully compiled and parsed streaming JSON target.")
		print("[LLMClient] =========================================\n")
		generation_completed.emit(final_json.data)
	else:
		_save_debug_output(output_text, reasoning_text, "JSON_PARSE_FAIL")
		print("[LLMClient] Failed to parse final constructed JSON from stream.")
		print("Reconstructed string was: ", output_text)
		generation_failed.emit("Failed to parse the final JSON object.")

func _save_debug_output(output: String, reasoning: String, status: String = "OK"):
	var dir = DirAccess.open("user://")
	if not dir.dir_exists("debug"):
		dir.make_dir("debug")

	var backend = "openai" if _is_local_openai else "gemini"
	var timestamp = Time.get_datetime_string_from_system().validate_node_name()
	var filename = "user://debug/llm_%s_%s_%s.txt" % [backend, status, timestamp]

	var file = FileAccess.open(filename, FileAccess.WRITE)
	if file:
		file.store_string(output if not output.is_empty() else "(no output)")
		if not reasoning.is_empty():
			file.store_string("\n\n=== REASONING ===\n" + reasoning)
		file.close()
		print("[LLMClient] Saved debug output (%s) to: %s  [output=%d chars, reasoning=%d chars]" % [status, filename, output.length(), reasoning.length()])
