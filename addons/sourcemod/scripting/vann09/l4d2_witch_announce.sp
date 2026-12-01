/*
 * L4D2 Witch Announcer
 *
 * Mesmo estilo do l4d2_tank_announce: aviso no chat + som quando a witch nasce.
 * - Witch de flow: mostra a % em que ela nasceu (l4d_boss_percent).
 * - Mapas de witch fixa (static_witch_map) ou sem % conhecida: aviso sem a %.
 * - Avisa so a primeira witch de cada metade (mapas como c6m1 tem varias witches fixas).
 */

#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools_sound>
#include <colors>
#undef REQUIRE_PLUGIN
#include <l4d2_boss_percents>
#include <witch_and_tankifier>
#define REQUIRE_PLUGIN

#define PLUGIN_VERSION "1.0"
#define WITCH_SOUND "ui/beepclear.wav"

ConVar g_cvSound,
       g_cvOnce;

bool g_bAnnounced;

public Plugin myinfo =
{
	name = "L4D2 Witch Announcer",
	author = "vann09",
	description = "Announce in chat and via a sound when a Witch has spawned",
	version = PLUGIN_VERSION,
	url = ""
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	// l4d2_boss_percents.inc nao marca os natives como opcionais
	MarkNativeAsOptional("GetStoredWitchPercent");
	return APLRes_Success;
}

public void OnPluginStart()
{
	LoadTranslations("l4d2_witch_announce.phrases");

	g_cvSound = CreateConVar("l4d2_witch_announce_sound", "1", "Play a sound when a Witch spawns", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_cvOnce = CreateConVar("l4d2_witch_announce_once", "1", "Announce only the first Witch of each round half", FCVAR_NOTIFY, true, 0.0, true, 1.0);

	HookEvent("round_start", Event_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("witch_spawn", Event_WitchSpawn, EventHookMode_PostNoCopy);
}

public void OnMapStart()
{
	PrecacheSound(WITCH_SOUND);
	g_bAnnounced = false;
}

void Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	g_bAnnounced = false;
}

void Event_WitchSpawn(Event event, const char[] name, bool dontBroadcast)
{
	if (g_cvOnce.BoolValue && g_bAnnounced)
		return;

	g_bAnnounced = true;

	int percent = GetFlowWitchPercent();
	if (percent > 0)
		CPrintToChatAll("%t", "SpawnedAt", percent);
	else
		CPrintToChatAll("%t", "Spawned");

	if (g_cvSound.BoolValue)
		EmitSoundToAll(WITCH_SOUND);
}

// % da witch de flow; 0 se o mapa tem witch fixa ou a % nao esta disponivel.
int GetFlowWitchPercent()
{
	if (GetFeatureStatus(FeatureType_Native, "IsStaticWitchMap") == FeatureStatus_Available && IsStaticWitchMap())
		return 0;

	if (GetFeatureStatus(FeatureType_Native, "GetStoredWitchPercent") != FeatureStatus_Available)
		return 0;

	return GetStoredWitchPercent();
}
