class_name LLMClient
extends Node

signal generation_completed(response: Dictionary)
signal generation_failed(error_message: String)

enum Provider { GEMINI, LOCAL }
@export var current_provider: Provider = Provider.GEMINI

@export var gemini_api_key: String = ""
@export var local_endpoint_url: String = "http://localhost:11434/api/generate" # Default for Ollama
@export var model_name: String = "gemini-2.5-flash" # or specific local model

var _http_client: HTTPClient
var _is_requesting := false
var _response_body: PackedByteArray
var _request_url := ""
var _request_headers := PackedStringArray()
var _request_payload := ""
var _request_sent := false

func _ready():
	_http_client = HTTPClient.new()
	set_process(false)

func generate_json(prompt: String, schema: Dictionary) -> void:
	if _is_requesting:
		generation_failed.emit("Already requesting.")
		return
		
	_is_requesting = true
	_request_sent = false
	_response_body.clear()
	
	if get_node_or_null("/root/SettingsManager"):
		var key = SettingsManager.get_setting("api", "gemini_key", "")
		if not key.is_empty():
			gemini_api_key = key
			
		var model = SettingsManager.get_setting("api", "gemini_model", "")
		if not model.is_empty():
			model_name = model
	
	print("\n[LLMClient] =========================================")
	print("[LLMClient] Starting JSON generation request...")
	print("[LLMClient] Model: ", model_name)
	
	var host = ""
	var port = 443
	var use_tls = true
	_request_url = ""
	
	if current_provider == Provider.GEMINI:
		if gemini_api_key.is_empty():
			generation_failed.emit("Gemini API key is missing.")
			_is_requesting = false
			return
			
		host = "generativelanguage.googleapis.com"
		port = 443
		_request_url = "/v1beta/models/%s:streamGenerateContent?alt=sse&key=%s" % [model_name, gemini_api_key]
		
		# Wrap schema in Gemini response_schema format
		var payload = {
			"contents": [{
				"parts": [{"text": prompt}]
			}],
			"generationConfig": {
				"response_mime_type": "application/json",
				"response_schema": schema
			}
		}
		_request_headers = PackedStringArray(["Content-Type: application/json"])
		_request_payload = JSON.stringify(payload)
	else:
		# Local example (e.g., Ollama or standard OpenAI compatible API)
		if local_endpoint_url.begins_with("https://"):
			use_tls = true
			var remainder = local_endpoint_url.substr(8)
			var slash_idx = remainder.find("/")
			var host_port = remainder.substr(0, slash_idx) if slash_idx != -1 else remainder
			_request_url = remainder.substr(slash_idx) if slash_idx != -1 else "/"
			if ":" in host_port:
				var parts = host_port.split(":")
				host = parts[0]
				port = int(parts[1])
			else:
				host = host_port
				port = 443
		else:
			use_tls = false
			var remainder = local_endpoint_url.trim_prefix("http://")
			var slash_idx = remainder.find("/")
			var host_port = remainder.substr(0, slash_idx) if slash_idx != -1 else remainder
			_request_url = remainder.substr(slash_idx) if slash_idx != -1 else "/"
			if ":" in host_port:
				var parts = host_port.split(":")
				host = parts[0]
				port = int(parts[1])
			else:
				host = host_port
				port = 80
				
		var payload = {
			"model": model_name,
			"prompt": prompt,
			"stream": true,
			"format": "json" # Many local models support this
		}
		_request_headers = PackedStringArray(["Content-Type: application/json"])
		_request_payload = JSON.stringify(payload)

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
			print(text)

func _finish_request(success: bool):
	_is_requesting = false
	set_process(false)
	_http_client.close()
	
	if not success:
		generation_failed.emit("HTTP Request Failed/Disconnected.")
		return
		
	var response_text = _response_body.get_string_from_utf8()
	var output_text = ""
	
	if current_provider == Provider.GEMINI:
		if "data: " in response_text: # Streamed SSE chunks
			var lines = response_text.split("\n")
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
			if json.parse(response_text) == OK:
				var d = json.data
				if typeof(d) == TYPE_DICTIONARY and d.has("candidates") and d.candidates.size() > 0:
					output_text = d.candidates[0].content.parts[0].text
				elif typeof(d) == TYPE_DICTIONARY and d.has("error"):
					var msg = str(d.error.get("message", "Unknown"))
					print("[LLMClient] Gemini API Error: ", msg)
					generation_failed.emit("API Error: " + msg)
					return
	else:
		# Local Stream expected as NDJSON (Newline Delimited JSON)
		var lines = response_text.split("\n")
		for line in lines:
			line = line.strip_edges()
			if not line.is_empty():
				var json = JSON.new()
				if json.parse(line) == OK:
					if typeof(json.data) == TYPE_DICTIONARY and json.data.has("response"):
						output_text += str(json.data.response)
	
	# Save debug output to disk
	_save_debug_output(output_text, current_provider)
	
	var final_json = JSON.new()
	if final_json.parse(output_text) == OK:
		print("[LLMClient] Successfully compiled and parsed streaming JSON target.")
		print("[LLMClient] =========================================\n")
		generation_completed.emit(final_json.data)
	else:
		print("[LLMClient] Failed to parse final constructed JSON from stream.")
		print("Reconstructed string was: ", output_text)
		generation_failed.emit("Failed to parse the final JSON object.")

func _save_debug_output(text: String, provider: Provider):
	var dir = DirAccess.open("user://")
	if not dir.dir_exists("debug"):
		dir.make_dir("debug")
		
	var timestamp = Time.get_datetime_string_from_system().validate_node_name()
	var prov_str = "gemini" if provider == Provider.GEMINI else "local"
	var filename = "user://debug/llm_output_%s_%s.json" % [prov_str, timestamp]
	
	var file = FileAccess.open(filename, FileAccess.WRITE)
	if file:
		file.store_string(text)
		file.close()
		print("[LLMClient] Saved raw output to: ", filename)
