# Morph

Kill infected mobs to gain the **Pollinate** ability. With Pollinate, every mob you kill has a chance to rise again as your ally — fighting by your side like tamed wolves in Minecraft.

## How it works

1. **Gain Pollinate** — kill any infected mob (zombie, zombified animal, infected brute, etc.) to permanently unlock the ability
2. **Convert mobs** — every mob you kill is automatically converted into an ally (100% chance)
3. **Allies fight for you** — allies auto-attack nearby hostile mobs (zombies, brutes) within 16 blocks
4. **Allies follow you** — when no enemies are nearby, allies follow you and teleport if too far (30+ blocks)

## Ally behavior

- Clones the appearance of the original mob with a green tint
- Spawns with the mob's full max HP
- Attacks hostile mobs at melee range (4 damage, 0.8s cooldown)
- Jumps over obstacles while chasing or following
- Retaliates when punched by hostile mobs
- Owner cannot accidentally damage their own allies
- Immune to zombie infection
- Persists across sessions (saves owner, HP, and appearance)
- Death notification sent to owner when an ally falls

## Targeting

Allies will attack:
- All zombie-tagged entities (zombies, zombified animals, infected brutes)
- Brutes

Hostile mobs will target allies since allies are not zombie-tagged.

## Dependencies

- `infectious` (required)

## License

- Code: MIT
- Textures: CC BY-SA 4.0
