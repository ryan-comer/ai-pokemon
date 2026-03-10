class_name ImageClient
extends Node

signal image_generated(image_texture: ImageTexture)
signal generation_failed(error_message: String)

enum Provider { FLUX, LOCAL }
@export var current_provider: Provider = Provider.LOCAL

@export var api_key: String = "" # Replicate or similar for Flux API
@export var endpoint_url: String = "http://127.0.0.1:8188" # ComfyUI default

var _http_request: HTTPRequest
var _poll_request: HTTPRequest
var _download_request: HTTPRequest
var _poll_timer: Timer

var _current_prompt_id: String = ""

func _ready():
	_http_request = HTTPRequest.new()
	add_child(_http_request)
	_http_request.request_completed.connect(_on_request_completed)
	
	_poll_request = HTTPRequest.new()
	add_child(_poll_request)
	_poll_request.request_completed.connect(_on_poll_completed)
	
	_download_request = HTTPRequest.new()
	add_child(_download_request)
	_download_request.request_completed.connect(_on_download_completed)
	
	_poll_timer = Timer.new()
	_poll_timer.wait_time = 3.0
	_poll_timer.one_shot = true
	_poll_timer.timeout.connect(_on_poll_timeout)
	add_child(_poll_timer)

func generate_image(prompt: String, width: int = 1024, height: int = 1024) -> void:
	match current_provider:
		Provider.FLUX:
			_generate_flux(prompt)
		Provider.LOCAL:
			_generate_local(prompt, width, height)

func _generate_flux(prompt: String) -> void:
	# Keep existing logic just in case
	pass

func _generate_local(prompt: String, width: int = 1024, height: int = 1024) -> void:
	var actual_prompt = "2D pokedex art of " + prompt + " in the style of pokemon, solid white background, high contrast outline"
	
	var prefix = "pokemon_" + str(randi() % 1000000)
	var workflow = {}
	
	var selected_img_model = SettingsManager.get_setting("api", "image_model", "Flux 2 (dev)")
	
	if selected_img_model == "Flux 2 Klein":
		workflow = {
			"9": { "inputs": { "filename_prefix": prefix, "images": ["29", 0] }, "class_type": "SaveImage", "_meta": { "title": "Save Image" } },
			"29": { "inputs": { "image": ["75:65", 0] }, "class_type": "Image Remove Background (rembg)", "_meta": { "title": "Remove Background" } },
			"76": { "inputs": { "value": actual_prompt }, "class_type": "PrimitiveStringMultiline", "_meta": { "title": "Prompt" } },
			"75:61": { "inputs": { "sampler_name": "euler" }, "class_type": "KSamplerSelect", "_meta": { "title": "KSamplerSelect" } },
			"75:62": { "inputs": { "steps": 20, "width": ["75:68", 0], "height": ["75:69", 0] }, "class_type": "Flux2Scheduler", "_meta": { "title": "Flux2Scheduler" } },
			"75:63": { "inputs": { "cfg": 5, "model": ["75:70", 0], "positive": ["75:74", 0], "negative": ["75:67", 0] }, "class_type": "CFGGuider", "_meta": { "title": "CFGGuider" } },
			"75:64": { "inputs": { "noise": ["75:73", 0], "guider": ["75:63", 0], "sampler": ["75:61", 0], "sigmas": ["75:62", 0], "latent_image": ["75:66", 0] }, "class_type": "SamplerCustomAdvanced", "_meta": { "title": "SamplerCustomAdvanced" } },
			"75:65": { "inputs": { "samples": ["75:64", 0], "vae": ["75:72", 0] }, "class_type": "VAEDecode", "_meta": { "title": "VAE Decode" } },
			"75:66": { "inputs": { "width": ["75:68", 0], "height": ["75:69", 0], "batch_size": 1 }, "class_type": "EmptyFlux2LatentImage", "_meta": { "title": "Empty Flux 2 Latent" } },
			"75:67": { "inputs": { "text": "", "clip": ["75:71", 0] }, "class_type": "CLIPTextEncode", "_meta": { "title": "CLIP Text Encode (Negative Prompt)" } },
			"75:68": { "inputs": { "value": width }, "class_type": "PrimitiveInt", "_meta": { "title": "Width" } },
			"75:69": { "inputs": { "value": height }, "class_type": "PrimitiveInt", "_meta": { "title": "Height" } },
			"75:73": { "inputs": { "noise_seed": randi() % 100000000 }, "class_type": "RandomNoise", "_meta": { "title": "RandomNoise" } },
			"75:70": { "inputs": { "unet_name": "flux-2-klein-base-9b-nvfp4.safetensors", "weight_dtype": "default" }, "class_type": "UNETLoader", "_meta": { "title": "Load Diffusion Model" } },
			"75:71": { "inputs": { "clip_name": "qwen_3_8b_fp8mixed.safetensors", "type": "flux2", "device": "default" }, "class_type": "CLIPLoader", "_meta": { "title": "Load CLIP" } },
			"75:72": { "inputs": { "vae_name": "flux2-vae.safetensors" }, "class_type": "VAELoader", "_meta": { "title": "Load VAE" } },
			"75:74": { "inputs": { "text": ["76", 0], "clip": ["75:71", 0] }, "class_type": "CLIPTextEncode", "_meta": { "title": "CLIP Text Encode (Positive Prompt)" } }
		}
	else:
		workflow = {
			"6": { "inputs": { "text": actual_prompt, "clip": ["38", 0] }, "class_type": "CLIPTextEncode", "_meta": { "title": "CLIP Text Encode (Positive Prompt)" } },
			"8": { "inputs": { "samples": ["13", 0], "vae": ["10", 0] }, "class_type": "VAEDecode", "_meta": { "title": "VAE Decode" } },
			"9": { "inputs": { "filename_prefix": prefix, "images": ["29", 0] }, "class_type": "SaveImage", "_meta": { "title": "Save Image" } },
			"10": { "inputs": { "vae_name": "flux2-vae.safetensors" }, "class_type": "VAELoader", "_meta": { "title": "Load VAE" } },
			"12": { "inputs": { "unet_name": "flux2-dev-nvfp4-mixed.safetensors", "weight_dtype": "default" }, "class_type": "UNETLoader", "_meta": { "title": "Load Diffusion Model" } },
			"13": { "inputs": { "noise": ["25", 0], "guider": ["22", 0], "sampler": ["16", 0], "sigmas": ["48", 0], "latent_image": ["47", 0] }, "class_type": "SamplerCustomAdvanced", "_meta": { "title": "SamplerCustomAdvanced" } },
			"16": { "inputs": { "sampler_name": "euler" }, "class_type": "KSamplerSelect", "_meta": { "title": "KSamplerSelect" } },
			"22": { "inputs": { "model": ["12", 0], "conditioning": ["26", 0] }, "class_type": "BasicGuider", "_meta": { "title": "BasicGuider" } },
			"25": { "inputs": { "noise_seed": randi() % 100000000 }, "class_type": "RandomNoise", "_meta": { "title": "RandomNoise" } },
			"26": { "inputs": { "guidance": 4.0, "conditioning": ["6", 0] }, "class_type": "FluxGuidance", "_meta": { "title": "FluxGuidance" } },
			"29": { "inputs": { "image": ["8", 0] }, "class_type": "Image Remove Background (rembg)", "_meta": { "title": "Remove Background" } },
			"38": { "inputs": { "clip_name": "mistral_3_small_flux2_fp8.safetensors", "type": "flux2", "device": "default" }, "class_type": "CLIPLoader", "_meta": { "title": "Load CLIP" } },
			"47": { "inputs": { "width": width, "height": height, "batch_size": 1 }, "class_type": "EmptyFlux2LatentImage", "_meta": { "title": "Empty Flux 2 Latent" } },
			"48": { "inputs": { "steps": 20, "width": width, "height": height }, "class_type": "Flux2Scheduler", "_meta": { "title": "Flux2Scheduler" } }
		}
	
	var payload = {
		"prompt": workflow
	}
	var headers = ["Content-Type: application/json"]
	var _err = _http_request.request(endpoint_url + "/prompt", headers, HTTPClient.METHOD_POST, JSON.stringify(payload))

func _on_request_completed(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray):
	if result != HTTPRequest.RESULT_SUCCESS or response_code != 200:
		generation_failed.emit("Failed to make ComfyUI prompt request.")
		return
		
	var response_text = body.get_string_from_utf8()
	var json = JSON.new()
	if json.parse(response_text) == OK:
		_current_prompt_id = json.data.get("prompt_id", "")
		if _current_prompt_id != "":
			print("ComfyUI Task Queued: ", _current_prompt_id)
			_poll_timer.start()
		else:
			generation_failed.emit("ComfyUI didn't return a prompt_id.")

func _on_poll_timeout():
	var url = endpoint_url + "/history/" + _current_prompt_id
	var _err = _poll_request.request(url)

func _on_poll_completed(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray):
	if result != HTTPRequest.RESULT_SUCCESS or response_code != 200:
		# Maybe just retry? 
		_poll_timer.start()
		return
		
	var response_text = body.get_string_from_utf8()
	var json = JSON.new()
	if json.parse(response_text) == OK and json.data.has(_current_prompt_id):
		# Finished
		var history_data = json.data[_current_prompt_id]
		if history_data.has("outputs") and history_data.outputs.has("9"):
			var images = history_data.outputs["9"].get("images", [])
			if images.size() > 0:
				var filename = images[0].get("filename", "")
				var subfolder = images[0].get("subfolder", "")
				var type = images[0].get("type", "output")
				var download_url = endpoint_url + "/view?filename=" + filename.uri_encode() + "&subfolder=" + subfolder.uri_encode() + "&type=" + type.uri_encode()
				print("ComfyUI Task Complete! Downloading: ", download_url)
				var _err = _download_request.request(download_url)
				return
				
	# Not finished yet loosely
	_poll_timer.start()

func _on_download_completed(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray):
	if result != HTTPRequest.RESULT_SUCCESS or response_code != 200:
		generation_failed.emit("ComfyUI Image Download Failed.")
		return
		
	var img = Image.new()
	var err = img.load_png_from_buffer(body)
	if err == OK:
		var tex = ImageTexture.create_from_image(img)
		image_generated.emit(tex)
	else:
		generation_failed.emit("Failed to load generated image from buffer.")
