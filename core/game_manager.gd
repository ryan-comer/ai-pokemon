extends Node

signal play_state_changed(is_playing: bool)
signal current_region_changed(region: RegionData)

var is_playing: bool = false
var is_in_dialogue: bool = false
var current_world: GameWorldData
var current_save: PlayerSaveData
var current_region: RegionData
var player_party: Array[PokemonData] = []
var seen_pokemon: Dictionary = {} # ID -> PokemonData

var player_combat_party: Array[PokemonData] = []
var enemy_combat_party: Array[PokemonData] = []

func _ready():
	print("GameManager initialized.")
	
func start_game():
	is_playing = true
	play_state_changed.emit(is_playing)

func move_to_region(region: RegionData):
	current_region = region
	current_region_changed.emit(region)
	print("Entered region: ", region.name)

func add_to_party(pokemon: PokemonData):
	if player_party.size() < 6:
		player_party.append(pokemon)
		seen_pokemon[pokemon.id] = pokemon
		print("Added ", pokemon.name, " to party.")
	else:
		print("Party is full!")
