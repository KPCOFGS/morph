-- Morph Mod
-- Kill infected mobs to gain the Pollinate ability.
-- With Pollinate, hitting mobs has a 30% chance to convert them into allies.
-- Allies auto-attack hostile mobs and follow their owner like dogs.

local S = core.get_translator("morph")
local storage = core.get_mod_storage()

-- =============================================================================
-- Configuration
-- =============================================================================

local POLLINATE_CHANCE   = 1.0   -- 100% on kill
local ALLY_SPEED         = 4.0
local ALLY_DAMAGE        = 4
local ALLY_ATTACK_RANGE  = 16
local ALLY_ATTACK_DIST   = 2.5
local ALLY_FOLLOW_DIST   = 5
local ALLY_TELEPORT_DIST = 30
local ALLY_DEFAULT_HP    = 20
local ALLY_JUMP_HEIGHT   = 6

local ZOMBIE_TAG = "infectious:aggressive"

-- =============================================================================
-- Pollinate ability tracking (persisted via mod storage)
-- =============================================================================

local function has_pollinate(name)
    return storage:get_int("pollinate_" .. name) == 1
end

local function grant_pollinate(name)
    storage:set_int("pollinate_" .. name, 1)
end

-- =============================================================================
-- Per-player ally tracking
-- =============================================================================

local player_allies = {}

core.register_on_joinplayer(function(player)
    player_allies[player:get_player_name()] = {}
end)

core.register_on_leaveplayer(function(player)
    player_allies[player:get_player_name()] = nil
end)

local function remove_ally_from_list(owner, obj)
    if not owner or not player_allies[owner] then return end
    for i, o in ipairs(player_allies[owner]) do
        if o == obj then
            table.remove(player_allies[owner], i)
            return
        end
    end
end

-- =============================================================================
-- Helpers
-- =============================================================================

local function is_hostile(obj)
    if not obj then return false end
    local ent = obj:get_luaentity()
    if not ent then return false end
    -- Zombies/infected mobs
    if ent._zombie_tag == ZOMBIE_TAG then return true end
    -- Brutes
    if ent.name == "infectious:brute" then return true end
    return false
end

local function is_ally(obj)
    if not obj then return false end
    local ent = obj:get_luaentity()
    return ent and ent.name == "morph:ally"
end

local function is_blocked(pos)
    local node = core.get_node(vector.round(pos))
    local def = core.registered_nodes[node.name]
    return def and def.walkable
end

local function ally_move_toward(self, target_pos, speed)
    local pos = self.object:get_pos()
    if not pos or not target_pos then return end

    local vel = self.object:get_velocity() or {x = 0, y = 0, z = 0}
    local new_y = vel.y

    local dir = vector.direction(pos, target_pos)
    dir.y = 0
    if vector.length(dir) < 0.01 then return end
    dir = vector.normalize(dir)

    self.object:set_yaw(math.atan2(-dir.x, dir.z))

    -- Jump if blocked
    local front_feet = {x = pos.x + dir.x, y = pos.y, z = pos.z + dir.z}
    if is_blocked(front_feet) then
        local front_head = {x = pos.x + dir.x, y = pos.y + 1, z = pos.z + dir.z}
        if not is_blocked(front_head) then
            if vel.y >= -0.5 and vel.y <= 0.5 then
                new_y = ALLY_JUMP_HEIGHT
            end
        end
    end

    self.object:set_velocity({
        x = dir.x * speed,
        y = new_y,
        z = dir.z * speed,
    })
end

-- Animation frames: character.b3d vs animalia meshes
local function get_anim_frames(mesh)
    if mesh and mesh:find("character") then
        return {
            stand = {x = 0, y = 79},
            walk  = {x = 168, y = 187},
        }
    end
    -- Animalia-style models
    return {
        stand = {x = 1, y = 60},
        walk  = {x = 70, y = 89},
    }
end

-- =============================================================================
-- Ally entity
-- =============================================================================

core.register_entity("morph:ally", {
    initial_properties = {
        physical = true,
        collide_with_objects = true,
        collisionbox = {-0.35, 0, -0.35, 0.35, 1.0, 0.35},
        selectionbox = {-0.35, 0, -0.35, 0.35, 1.0, 0.35},
        visual = "mesh",
        mesh = "character.b3d",
        textures = {"morph_particle.png"},
        makes_footstep_sound = true,
        stepheight = 1.1,
        static_save = true,
    },

    _hp = ALLY_DEFAULT_HP,
    _max_hp = ALLY_DEFAULT_HP,
    _owner = nil,
    _target = nil,
    _attack_timer = 0,
    _retarget_timer = 0,
    _anim = "",
    _anim_frames = nil,
    _orig_props = nil,

    on_activate = function(self, staticdata)
        self.object:set_acceleration({x = 0, y = -9.81, z = 0})
        self.object:set_armor_groups({fleshy = 0, immortal = 1})

        if staticdata and staticdata ~= "" then
            local data = core.deserialize(staticdata)
            if data then
                self._hp = data.hp or ALLY_DEFAULT_HP
                self._max_hp = data.max_hp or ALLY_DEFAULT_HP
                self._owner = data.owner
                self._orig_props = data.orig_props
                if data.orig_props then
                    self.object:set_properties(data.orig_props)
                end
            end
        end

        -- Green tint to identify as ally
        self.object:set_texture_mod("^[colorize:#00ff0025")

        -- Determine animation frames from current mesh
        local props = self.object:get_properties()
        self._anim_frames = get_anim_frames(props.mesh)

        -- Register with owner's ally list
        if self._owner and player_allies[self._owner] then
            table.insert(player_allies[self._owner], self.object)
        end
    end,

    on_step = function(self, dtime)
        local pos = self.object:get_pos()
        if not pos then return end

        -- Death
        if (self._hp or 1) <= 0 then
            core.add_particlespawner({
                amount = 15, time = 0.3,
                minpos = vector.subtract(pos, 0.5),
                maxpos = vector.add(pos, {x = 0.5, y = 1, z = 0.5}),
                minvel = {x = -1, y = 0.5, z = -1},
                maxvel = {x = 1, y = 2, z = 1},
                minexptime = 0.5, maxexptime = 1.0,
                minsize = 1, maxsize = 2,
                texture = "morph_particle.png^[colorize:#00ff00A0",
                glow = 8,
            })
            if self._owner then
                core.chat_send_player(self._owner,
                    core.colorize("#ff4444", "One of your allies has fallen!"))
            end
            remove_ally_from_list(self._owner, self.object)
            self.object:remove()
            return
        end

        -- Retarget every 1 second
        self._retarget_timer = (self._retarget_timer or 0) + dtime
        if self._retarget_timer >= 1.0 then
            self._retarget_timer = 0

            -- Validate current target
            if self._target then
                local tpos = self._target:get_pos()
                if not tpos or not is_hostile(self._target) then
                    self._target = nil
                end
            end

            -- Find nearest hostile if no target
            if not self._target then
                local best = nil
                local best_dist = ALLY_ATTACK_RANGE
                for _, obj in ipairs(core.get_objects_inside_radius(pos, ALLY_ATTACK_RANGE)) do
                    if is_hostile(obj) then
                        local opos = obj:get_pos()
                        if opos then
                            local d = vector.distance(pos, opos)
                            if d < best_dist then
                                best_dist = d
                                best = obj
                            end
                        end
                    end
                end
                self._target = best
            end
        end

        -- Combat: attack hostile target
        if self._target then
            local tpos = self._target:get_pos()
            if tpos then
                local dist = vector.distance(pos, tpos)
                if dist <= ALLY_ATTACK_DIST then
                    -- In melee range: attack
                    self._attack_timer = (self._attack_timer or 0) + dtime
                    if self._attack_timer >= 0.8 then
                        self._attack_timer = 0
                        local dir = vector.direction(pos, tpos)
                        self._target:punch(self.object, 1.0, {
                            full_punch_interval = 1.0,
                            damage_groups = {fleshy = ALLY_DAMAGE},
                        }, dir)
                    end
                    local dir = vector.direction(pos, tpos)
                    self.object:set_yaw(math.atan2(-dir.x, dir.z))
                    self:_set_anim("walk")
                else
                    -- Chase target
                    ally_move_toward(self, tpos, ALLY_SPEED)
                    self:_set_anim("walk")
                end
            end
            return
        end

        -- No hostile target: follow owner
        local owner = self._owner and core.get_player_by_name(self._owner)
        if owner then
            local opos = owner:get_pos()
            if opos then
                local dist = vector.distance(pos, opos)
                if dist > ALLY_TELEPORT_DIST then
                    -- Teleport to owner if too far
                    local tp = vector.add(opos, {
                        x = math.random(-2, 2), y = 0.5, z = math.random(-2, 2),
                    })
                    self.object:set_pos(tp)
                elseif dist > ALLY_FOLLOW_DIST then
                    -- Walk toward owner
                    ally_move_toward(self, opos, ALLY_SPEED)
                    self:_set_anim("walk")
                else
                    -- Idle near owner
                    local vel = self.object:get_velocity()
                    self.object:set_velocity({x = 0, y = vel and vel.y or 0, z = 0})
                    self:_set_anim("stand")
                end
                return
            end
        end

        -- Owner offline: idle
        local vel = self.object:get_velocity()
        self.object:set_velocity({x = 0, y = vel and vel.y or 0, z = 0})
        self:_set_anim("stand")
    end,

    on_punch = function(self, puncher, time_from_last_punch, tool_capabilities, dir, damage)
        -- Owner can't hurt their own allies
        if puncher and puncher:is_player()
                and puncher:get_player_name() == self._owner then
            return true  -- cancel damage
        end

        local dmg = 1
        if tool_capabilities and tool_capabilities.damage_groups then
            dmg = tool_capabilities.damage_groups.fleshy or 1
        end

        self._hp = self._hp - dmg

        -- Green flash feedback
        self.object:set_texture_mod("^[colorize:#00ff0060")
        if self._hp > 0 then
            core.after(0.15, function()
                if self.object and self.object:get_pos() then
                    self.object:set_texture_mod("^[colorize:#00ff0025")
                end
            end)
        end

        -- If punched by a hostile, retaliate
        if puncher and not puncher:is_player() and is_hostile(puncher) then
            self._target = puncher
        end
    end,

    _set_anim = function(self, name)
        if self._anim == name then return end
        self._anim = name
        local frames = self._anim_frames or get_anim_frames(nil)
        if name == "stand" then
            self.object:set_animation(frames.stand, 15, 0, true)
        elseif name == "walk" then
            self.object:set_animation(frames.walk, 30, 0, true)
        end
    end,

    get_staticdata = function(self)
        return core.serialize({
            hp = self._hp,
            max_hp = self._max_hp,
            owner = self._owner,
            orig_props = self._orig_props,
        })
    end,
})

-- =============================================================================
-- Convert a mob into an ally
-- =============================================================================

-- Capture mob data before it gets killed (call BEFORE the original on_punch)
local function capture_mob_data(obj)
    local pos = obj:get_pos()
    if not pos then return nil end

    local props = obj:get_properties()
    local ent = obj:get_luaentity()

    local hp = ALLY_DEFAULT_HP
    if ent then
        -- Try max HP fields first
        if ent.max_health and ent.max_health > 0 then
            hp = ent.max_health
        elseif ent._max_hp and ent._max_hp > 0 then
            hp = ent._max_hp
        end
        -- If no max HP found, check the entity definition for the initial _hp value
        if hp == ALLY_DEFAULT_HP and ent.name then
            local def = core.registered_entities[ent.name]
            if def and def._hp and def._hp > 0 then
                hp = def._hp
            end
        end
    end
    if hp == ALLY_DEFAULT_HP then
        local props_hp = props.hp_max
        if props_hp and props_hp > 0 and props_hp ~= 10 then
            hp = props_hp
        end
    end

    return {
        pos = {x = pos.x, y = pos.y, z = pos.z},
        hp = hp,
        mesh = props.mesh,
        orig_props = {
            visual = props.visual,
            mesh = props.mesh,
            textures = props.textures,
            visual_size = props.visual_size,
            collisionbox = props.collisionbox,
            selectionbox = props.selectionbox or props.collisionbox,
        },
    }
end

-- Spawn an ally from previously captured mob data
local function spawn_ally_from_data(data, player)
    if not data then return false end

    local pos = data.pos

    -- Spawn ally
    local ally = core.add_entity(pos, "morph:ally")
    if not ally then return false end

    local ally_ent = ally:get_luaentity()
    if not ally_ent then return false end

    local pname = player:get_player_name()
    ally_ent._owner = pname
    ally_ent._hp = data.hp
    ally_ent._max_hp = data.hp
    ally_ent._orig_props = data.orig_props

    -- Apply cloned appearance
    ally:set_properties(data.orig_props)
    ally_ent._anim_frames = get_anim_frames(data.mesh)
    ally:set_texture_mod("^[colorize:#00ff0025")

    -- Register with owner
    if player_allies[pname] then
        table.insert(player_allies[pname], ally)
    end

    -- Pollinate particles
    core.add_particlespawner({
        amount = 20, time = 0.5,
        minpos = vector.subtract(pos, 0.5),
        maxpos = vector.add(pos, {x = 0.5, y = 1.5, z = 0.5}),
        minvel = {x = -1, y = 0.5, z = -1},
        maxvel = {x = 1, y = 2, z = 1},
        minexptime = 0.5, maxexptime = 1.0,
        minsize = 1, maxsize = 2,
        texture = "morph_particle.png^[colorize:#00ff00A0",
        glow = 10,
    })

    core.chat_send_player(pname,
        core.colorize("#00ff00", "A mob has joined your side!"))
    return true
end

-- =============================================================================
-- Entity names to skip when wrapping on_punch
-- =============================================================================

local skip_entities = {
    ["morph:ally"] = true,
    ["__builtin:item"] = true,
    ["__builtin:falling_node"] = true,
    ["visual_harm_1ndicators:hpbar"] = true,
}

-- =============================================================================
-- After all mods load: wrap entity on_punch for kill detection + pollinate
-- =============================================================================

core.register_on_mods_loaded(function()
    for name, def in pairs(core.registered_entities) do
        if skip_entities[name] then goto continue end

        local orig_punch = def.on_punch
        local is_zombie_entity = (def._zombie_tag == ZOMBIE_TAG)
        local is_boss = name:find("boss")

        def.on_punch = function(self, puncher, time_from_last_punch,
                                tool_capabilities, dir, damage)
            -- Only care about player punches for morph logic
            local is_player_punch = puncher and puncher:is_player()

            -- Capture mob data BEFORE the original on_punch (which may kill/remove it)
            local mob_data
            if is_player_punch and not is_boss then
                mob_data = capture_mob_data(self.object)
            end

            -- Call original on_punch
            local ret
            if orig_punch then
                ret = orig_punch(self, puncher, time_from_last_punch,
                                 tool_capabilities, dir, damage)
            end

            if not is_player_punch then return ret end
            local pname = puncher:get_player_name()

            -- Check if the mob died: entity removed OR _hp <= 0
            local dead = false
            local has_obj = self.object and self.object:get_pos()
            if not has_obj then
                dead = true
            elseif self._hp and self._hp <= 0 then
                dead = true
            elseif self.hp and self.hp <= 0 then
                dead = true
            else
                local hp = self.object:get_hp()
                if hp and hp <= 0 then dead = true end
            end

            if not dead then return ret end

            -- Grant pollinate when killing an infected mob
            if is_zombie_entity then
                if not has_pollinate(pname) then
                    grant_pollinate(pname)
                    core.chat_send_player(pname,
                        core.colorize("#00ff00",
                            "You acquired the Pollinate ability! "
                            .. "Kill mobs to convert them to allies."))
                    local ppos = puncher:get_pos()
                    if ppos then
                        core.add_particlespawner({
                            amount = 30, time = 1.0,
                            minpos = vector.subtract(ppos, 0.5),
                            maxpos = vector.add(ppos, {x = 0.5, y = 2, z = 0.5}),
                            minvel = {x = -0.5, y = 0.5, z = -0.5},
                            maxvel = {x = 0.5, y = 1.5, z = 0.5},
                            minexptime = 1, maxexptime = 2,
                            minsize = 1, maxsize = 3,
                            texture = "morph_particle.png^[colorize:#00ff00C0",
                            glow = 14,
                        })
                    end
                end
            end

            -- Pollinate: convert killed mob into an ally (30% chance)
            if not is_boss
                    and has_pollinate(pname)
                    and math.random() <= POLLINATE_CHANCE
                    and mob_data then
                -- Remove the entity if it's still around (hp<=0 but not yet removed)
                if self.object and self.object:get_pos() then
                    self.object:remove()
                end
                spawn_ally_from_data(mob_data, puncher)
            end

            return ret
        end

        ::continue::
    end
    core.log("action", "[morph] Entity on_punch handlers wrapped for pollinate system")
end)

core.log("action", "[morph] Loaded!")
