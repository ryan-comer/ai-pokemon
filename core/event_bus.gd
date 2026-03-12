extends Node

signal on_attack_started(attacker: CombatPokemon, defender: CombatPokemon, move_data: Dictionary)
signal on_damage_calculated(attacker: CombatPokemon, defender: CombatPokemon, amount: int, move_type: String)
signal on_damage_dealt(target: CombatPokemon, amount: int)
signal on_status_applied(target: CombatPokemon, status_type: String)
signal on_turn_end(active_player: CombatPokemon, active_enemy: CombatPokemon)
signal on_faint(fainted_pokemon: CombatPokemon)
signal on_game_event(event_description: String, context: Dictionary)
signal on_quests_updated()
signal on_world_action(action_type: String, params: Dictionary)
