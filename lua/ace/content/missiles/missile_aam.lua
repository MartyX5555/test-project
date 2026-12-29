
--define the class
ACE.RegisterWeaponClass("AAM", {
	type           = "missile",
	spread         = 1,
	name           = "[AAM] - Air-To-Air Missile",
	desc           = ACETranslation.MissileClasses[1],
	muzzleflash    = "40mm_muzzleflash_noscale",
	rofmod         = 1,
	sound          = "acf_extra/airfx/rocket_fire2.mp3",
	soundDistance  = " ",
	soundNormal    = " ",
	effect         = "Rocket Motor Missile1",
	year           = 1953,
	reloadmul      = 8
} )

-- The AIM-9 Sidewinder. The perfect choice for dogfights at short range. Although respectable payload, still tiny.
ACE.RegisterWeapon("AIM-9 AAM", {								-- id
	name             = "AIM-9 Missile",
	desc             = "The gold standard in airborne jousting sticks. Agile and reliable with a rather underwhelming effective range, this homing missile is the weapon of choice for dogfights.\nSeeks 20 degrees, so well suited to dogfights.",
	model            = "models/missiles/aim9m.mdl",
	effect           = "Rocket Motor Missile1",
	gunclass         = "AAM",
	rack             = "1xRK",							-- Which rack to spawn this missile on?
	length           = 214,
	caliber          = 12.7,
	weight           = 75,								-- Don't scale down the weight though!
	rofmod           = 0.5,
	year             = 1953,
	modeldiameter    = 13.66,
	bodydiameter     = 6.1, -- If this ordnance has fixed fins. Add this to count the body without finds, to ensure the missile will fit properly on the rack (doesnt affect the ammo dimension)
	rotmult          = 0.5,	-- Adjust this if you see that your missile falls too quickly. 0 to deny falling

	round = {
		-- ACE dev flight model (m/s, seconds, degrees)
		flight = {
			turnrate           = 120,
			finefficiency      = 0.75,
			thrusterturnrate   = 0,
			thrust             = 60,
			burntime           = 2,
			startdelay         = 0,
			launchkick         = 0,
			boostacceleration  = 300,
			boostertime        = 0.25,
			boostdelay         = 0,
			fusetime           = 19,
			dragcoef           = 0.0005,
			predictiondelay    = 0.25,
		},
		model             = "models/missiles/aim9m.mdl",
		rackmdl           = "models/missiles/aim9m.mdl",
		maxlength         = 302,
		casing            = 0.1,							-- thickness of missile casing, cm
		armour            = 10,							-- effective armour thickness of casing, in mm
		propweight        = 1,								-- motor mass - motor casing
		thrust            = 25000,							-- average thrust - kg * in/s ^ 2	--was 100000
		burnrate          = 700,							-- cm ^ 3/s at average chamber pressure	--was 650
		starterpct        = 0.1,							-- percentage of the propellant consumed in the starter motor.  --was 0.2
		minspeed          = 12000,							-- minimum speed beyond which the fins work at 100% efficiency. Affects how agility is applied only
		dragcoef          = 0.002,							-- drag coefficient while falling
		dragcoefflight    = 0.03,							-- drag coefficient during flight
		finmul            = 0.025							-- fin multiplier (mostly used for unpropelled guidance)
	},

	ent        = "ace_rack",				-- A workaround ent which spawns an appropriate rack for the missile.
	guidance   = {"Dumb", "Infrared"},
	fuses      = {"Contact", "Radio"},

	racks	= {									-- a whitelist for racks that this missile can load into.  can also be a 'function(bulletData, rackEntity) return boolean end'
				["1xRK"] = true,
				["2xRK"] = true,
				["3xRK"] = true,
				["1xRK_small"] = true
			},

	seekcone           = 17.5,								-- getting inside this cone will get you locked.  Divided by 2 ('seekcone = 40' means 80 degrees total.)	--was 25
	viewcone           = 50,								-- getting outside this cone will break the lock.  Divided by 2.		--was 30
	seekreduction      = 0.3,		-- Fraction of the seek cone used to track once locked
	irccm              = 0.8,		-- Flare resistance, 0 = none, 1 = immune
	locktime           = 0.8,		-- Seconds needed to acquire a full lock

	agility            = 3,									-- multiplier for missile turn-rate.	--was 5
	armdelay           = 0.00,								-- minimum fuse arming delay		--was 0.4
	guidelay           = 0.25,								-- Required time (in seconds) for missile to start guiding at target once launched
	ghosttime          = 0.075,									-- Time where this missile will be unable to hit surfaces, in seconds
	SeekSensitivity    = 3
} )

--AIM-120 Sparrow. A medium-Range AAM missile, perfect for those who really need a decent boom in a single pass. Just remember that this is not an AIM-9 and is better to aim before.
ACE.RegisterWeapon("AIM-120 AAM", {							-- id
	name             = "AIM-120 Missile",
	desc             = "Faster than the AIM-9, but also a lot heavier. Burns hot and fast, with a good reach, but harder to lock with.  This long-range missile is sure to deliver one heck of a blast upon impact.\nSeeks only 20 degrees and less agile than its smaller stablemate, so choose your shots carefully.",
	model            = "models/missiles/aim120c.mdl",
	effect           = "Rocket Motor Missile1",
	gunclass         = "AAM",
	rack             = "1xRK",							-- Which rack to spawn this missile on?
	length           = 383,
	caliber          = 18,
	weight           = 125,								-- Don't scale down the weight though! --was 152, I cut that down to 1/2 an AIM-7s weight
	year             = 1991,
	rofmod           = 0.35,
	modeldiameter    = 20.41,						-- in cm
	bodydiameter     = 8.9, -- If this ordnance has fixed fins. Add this to count the body without finds, to ensure the missile will fit properly on the rack (doesnt affect the ammo dimension)
	rotmult          = 1,	-- Adjust this if you see that your missile falls too quickly. 0 to deny falling

	round = {
		-- ACE dev flight model (m/s, seconds, degrees)
		flight = {
			turnrate           = 15,
			finefficiency      = 0.15,
			thrusterturnrate   = 0,
			thrust             = 70,
			burntime           = 10,
			startdelay         = 0,
			launchkick         = 0,
			boostacceleration  = 350,
			boostertime        = 0.1,
			boostdelay         = 0,
			fusetime           = 19,
			dragcoef           = 0.00001,
			predictiondelay    = 0.35,
		},
		model             = "models/missiles/aim120c.mdl",
		rackmdl           = "models/missiles/aim120c.mdl",
		maxlength         = 370,
		casing            = 0.1,							-- thickness of missile casing, cm
		armour            = 10,							-- effective armour thickness of casing, in mm
		propweight        = 1,								-- motor mass - motor casing
		thrust            = 50000,							-- average thrust - kg * in/s ^ 2	--was 25000
		burnrate          = 700,							-- cm ^ 3/s at average chamber pressure	--was 450
		starterpct        = 0.02,							-- percentage of the propellant consumed in the starter motor.
		minspeed          = 23000,							-- minimum speed beyond which the fins work at 100% efficiency	--was 3000
		dragcoef          = 0.002,							-- drag coefficient while falling
		dragcoefflight    = 0.05,							-- drag coefficient during flight
		finmul            = 0.025							-- fin multiplier (mostly used for unpropelled guidance)
	},

	ent        = "ace_rack",				-- A workaround ent which spawns an appropriate rack for the missile.
	guidance   = {"Dumb", "Radar"},
	fuses      = {"Contact", "Radio"},

	racks		= {									-- a whitelist for racks that this missile can load into.
						["1xRK"] = true,
						["2xRK"] = true
					},

	seekcone           = 15,								-- getting inside this cone will get you locked.  Divided by 2 ('seekcone = 40' means 80 degrees total.)	--was 20
	viewcone           = 60,								-- getting outside this cone will break the lock.  Divided by 2.	--was 25
	irccm              = 0.7,		-- Flare resistance, 0 = none, 1 = immune
	seekreduction      = 0.3,		-- Fraction of the seek cone used to track once locked
	locktime           = 0.8,		-- Seconds needed to acquire a full lock
	pitbullrange       = 12000,		-- Distance in units where the missile switches from datalink to its own radar

	agility            = 3,									-- multiplier for missile turn-rate. -- was 2
	armdelay           = 0.00,								-- minimum fuse arming delay --was 0.3
	guidelay           = 0.25,								-- Required time (in seconds) for missile to start guiding at target once launched
	ghosttime          = 0.075,									-- Time where this missile will be unable to hit surfaces, in seconds
	SeekSensitivity    = 2.5
} )

--AIM-54 phoenix. Being faster and bigger than AIM-120, can deliver a single big blast against the target, however, this 300kgs piece of aerial destruction has a serious trouble
--with its seek cone and is suggested to AIM before launching.
ACE.RegisterWeapon("AIM-54 AAM", {							-- id
	name             = "AIM-54 Missile",
	desc             = "A supersonic long-range air to air missile, an early generation to AIM-120. This 300 kgs beast is decided to reduce your first opponent that it faces to ashes, of course, if its tiny seek cone is able to see it.",
	model            = "models/missiles/arend/aim54c.mdl",
	effect           = "Rocket Motor Missile1",
	gunclass         = "AAM",
	rack             = "1xRK",							-- Which rack to spawn this missile on?
	length           = 352,
	caliber          = 38.1,
	weight           = 463,								-- Don't scale down the weight though!
	year             = 1974,
	rofmod           = 0.32,
	modeldiameter    = 22,86,
	bodydiameter     = 15.4, -- If this ordnance has fixed fins. Add this to count the body without finds, to ensure the missile will fit properly on the rack (doesnt affect the ammo dimension)
	rotmult          = 6,	-- Adjust this if you see that your missile falls too quickly. 0 to deny falling

	round = {
		-- ACE dev flight model (m/s, seconds, degrees)
		flight = {
			turnrate           = 15,
			finefficiency      = 0.4,
			thrusterturnrate   = 6.5,
			thrust             = 45,
			burntime           = 15,
			startdelay         = 0,
			launchkick         = 0,
			boostacceleration  = 0,
			boostertime        = 0,
			boostdelay         = 0,
			fusetime           = 19,
			dragcoef           = 0.00005,
			predictiondelay    = 0.15,
		},
		model             = "models/missiles/arend/aim54c.mdl",
		rackmdl           = "models/missiles/arend/aim54c.mdl",
		maxlength         = 396,
		casing            = 0.1,							-- thickness of missile casing, cm
		armour            = 10,							-- effective armour thickness of casing, in mm
		propweight        = 5,								-- motor mass - motor casing
		thrust            = 140000,						-- average thrust - kg * in/s ^ 2	--was 10000
		burnrate          = 200,							-- cm ^ 3/s at average chamber pressure	--was 800
		starterpct        = 0.1,							-- percentage of the propellant consumed in the starter motor.
		minspeed          = 32000,							-- minimum speed beyond which the fins work at 100% efficiency  --was 1000
		dragcoef          = 0.01,							-- drag coefficient while falling
		dragcoefflight    = 0.1,							-- drag coefficient during flight
		finmul            = 0.05							-- fin multiplier (mostly used for unpropelled guidance)
	},

	ent                = "ace_rack",				-- A workaround ent which spawns an appropriate rack for the missile.
	guidance           = {"Dumb", "Radar"},
	fuses              = {"Contact", "Radio"},

	racks              = {["1xRK"] = true},					-- a whitelist for racks that this missile can load into.  can also be a 'function(bulletData, rackEntity) return boolean end'

	seekcone           = 15,									-- getting inside this cone will get you locked.  Divided by 2 ('seekcone = 40' means 80 degrees total.)  --was 4
	viewcone           = 60,								-- getting outside this cone will break the lock.  Divided by 2.
	irccm              = 0.5,		-- Flare resistance, 0 = none, 1 = immune
	seekreduction      = 0.5,		-- Fraction of the seek cone used to track once locked
	locktime           = 1.2,		-- Seconds needed to acquire a full lock
	pitbullrange       = 18000,		-- Distance in units where the missile switches from datalink to its own radar

	agility            = 3,									-- multiplier for missile turn-rate.  --was 0.7
	armdelay           = 0.00,								-- minimum fuse arming delay --was 0.3
	guidelay           = 0.5,								-- Required time (in seconds) for missile to start guiding at target once launched
	ghosttime          = 0.05,									-- Time where this missile will be unable to hit surfaces, in seconds
	SeekSensitivity    = 3
} )
