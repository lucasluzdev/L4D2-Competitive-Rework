/*
 * L4D2 No Bosses
 *
 * Usado nos modos 1v1 / 2v2 / 3v3: nenhum tank e nenhuma witch nascem.
 * - Flow (por % do mapa): ja desligado pelo witch_and_tankifier (sm_tank_can_spawn /
 *   sm_witch_can_spawn 0); este plugin e a garantia final.
 * - Bloqueia qualquer spawn de tank/witch feito pelo jogo (flow, eventos, scripts),
 *   a witch noiva (c6m1) e os estagios de tank dos finales.
 */

#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <left4dhooks>

#define FINALE_STAGE_TANK 8

ConVar g_cvNoTanks,
       g_cvNoWitches;

public Plugin myinfo =
{
	name = "L4D2 No Bosses",
	author = "vann09",
	description = "Blocks every tank and witch spawn, including finale tank stages.",
	version = "1.0",
	url = ""
};

public void OnPluginStart()
{
	g_cvNoTanks = CreateConVar("l4d2_no_tanks", "1", "Block every tank spawn (flow, events, finale stages).", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_cvNoWitches = CreateConVar("l4d2_no_witches", "1", "Block every witch spawn (including the c6m1 bride).", FCVAR_NOTIFY, true, 0.0, true, 1.0);
}

public void OnMapStart()
{
	// Garante que o diretor nao marque tank/witch de flow para os dois turnos.
	if (g_cvNoTanks.BoolValue)
	{
		L4D2Direct_SetVSTankToSpawnThisRound(0, false);
		L4D2Direct_SetVSTankToSpawnThisRound(1, false);
	}
	if (g_cvNoWitches.BoolValue)
	{
		L4D2Direct_SetVSWitchToSpawnThisRound(0, false);
		L4D2Direct_SetVSWitchToSpawnThisRound(1, false);
	}
}

public Action L4D_OnSpawnTank(const float vecPos[3], const float vecAng[3])
{
	return g_cvNoTanks.BoolValue ? Plugin_Handled : Plugin_Continue;
}

public Action L4D_OnSpawnWitch(const float vecPos[3], const float vecAng[3])
{
	return g_cvNoWitches.BoolValue ? Plugin_Handled : Plugin_Continue;
}

public Action L4D2_OnSpawnWitchBride(const float vecPos[3], const float vecAng[3])
{
	return g_cvNoWitches.BoolValue ? Plugin_Handled : Plugin_Continue;
}

// Estagio de tank do finale: pula o estagio (o finale segue para o proximo).
public Action L4D2_OnChangeFinaleStage(int &finaleType, const char[] arg)
{
	if (g_cvNoTanks.BoolValue && finaleType == FINALE_STAGE_TANK)
		return Plugin_Handled;

	return Plugin_Continue;
}
