/*
 * L4D2 Shuffle & Sort
 *
 * Reorganiza os jogadores que JA estao nos times (sobreviventes + infectados).
 * Espectadores sao ignorados: nao votam, nao entram e nao saem dos times.
 *
 *  !shuffle   votacao: embaralha os times de forma aleatoria
 *  !sort      votacao: monta os times mais equilibrados pelos niveis (1 a 5)
 *  !fshuffle / !fsort        (admin) aplica sem votacao
 *  !setlevel <jogador> <1-5> (admin) define o nivel e salva no arquivo
 *  !levels                   (admin) mostra o nivel dos jogadores nos times
 *  !reloadlevels             (admin) recarrega o arquivo de niveis
 *
 * Niveis: addons/sourcemod/configs/l4d2_shuffle_levels.txt (SteamID64 -> nivel),
 * editavel a mao. Quem nao esta no arquivo usa l4d2_shuffle_default_level.
 *
 * So funciona antes da partida comecar (readyup do primeiro mapa, placar 0 x 0),
 * com todas as vagas dos dois times ocupadas por humanos e sem mix em andamento.
 */

#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <left4dhooks>
#include <builtinvotes>
#include <colors>

#define PLUGIN_VERSION   "1.0"
#define LEVELS_FILE      "configs/l4d2_shuffle_levels.txt"
#define TEAM_SPECTATOR   1
#define TEAM_SURVIVOR    2
#define TEAM_INFECTED    3
#define MAX_TEAM_SIZE    8
#define MIN_LEVEL        1
#define MAX_LEVEL        5

enum ShuffleMode
{
	Mode_Shuffle = 0,
	Mode_Sort
}

ConVar g_cvDefaultLevel,
       g_cvVoteDuration;

KeyValues g_kvLevels;
char g_sLevelsPath[PLATFORM_MAX_PATH];

bool g_bAllowed = true,      // false depois que o round fica live (readyup)
     g_bMixInProgress = false,
     g_bApplying = false;

Handle g_hVote = null;
ShuffleMode g_eVoteMode;
int g_iVoteEligible;

// Aplicacao: userid de cada jogador e o time de destino
int g_iApplyUserId[MAX_TEAM_SIZE * 2],
    g_iApplyTeam[MAX_TEAM_SIZE * 2],
    g_iApplyCount,
    g_iApplyRetries;

public Plugin myinfo =
{
	name = "L4D2 Shuffle & Sort",
	author = "vann09",
	description = "Shuffles or balances (levels 1-5) the players already on survivors/infected.",
	version = PLUGIN_VERSION,
	url = ""
};

public void OnPluginStart()
{
	LoadTranslations("l4d2_shuffle.phrases");
	LoadTranslations("common.phrases");

	g_cvDefaultLevel = CreateConVar("l4d2_shuffle_default_level", "3", "Level used for players not listed in the levels file.", FCVAR_NOTIFY, true, float(MIN_LEVEL), true, float(MAX_LEVEL));
	g_cvVoteDuration = CreateConVar("l4d2_shuffle_vote_duration", "20", "Seconds the !shuffle / !sort vote stays open.", FCVAR_NOTIFY, true, 5.0, true, 60.0);

	RegConsoleCmd("sm_shuffle", Cmd_Shuffle, "Vote to shuffle the teams randomly.");
	RegConsoleCmd("sm_sort", Cmd_Sort, "Vote to balance the teams by player levels.");
	RegAdminCmd("sm_fshuffle", Cmd_ForceShuffle, ADMFLAG_GENERIC, "Shuffle the teams without a vote.");
	RegAdminCmd("sm_fsort", Cmd_ForceSort, ADMFLAG_GENERIC, "Balance the teams by level without a vote.");
	RegAdminCmd("sm_setlevel", Cmd_SetLevel, ADMFLAG_GENERIC, "sm_setlevel <player> <1-5> - set a player's level.");
	RegAdminCmd("sm_levels", Cmd_Levels, ADMFLAG_GENERIC, "Show the levels of the players on the teams.");
	RegAdminCmd("sm_reloadlevels", Cmd_ReloadLevels, ADMFLAG_GENERIC, "Reload the levels file.");

	BuildPath(Path_SM, g_sLevelsPath, sizeof(g_sLevelsPath), LEVELS_FILE);
	LoadLevels();
}

public void OnMapStart()
{
	g_bAllowed = true;
	g_bApplying = false;
	LoadLevels(); // pega edicoes manuais feitas no arquivo
}

public void OnRoundIsLive() // readyup
{
	g_bAllowed = false;
	CancelOurVote();
}

public void OnMixStarted() // l4d2_mix
{
	g_bMixInProgress = true;
	CancelOurVote();
}

public void OnMixStopped() // l4d2_mix
{
	g_bMixInProgress = false;
}

/* =============================================================================
 * Levels file
 * ========================================================================== */

void LoadLevels()
{
	delete g_kvLevels;
	g_kvLevels = new KeyValues("Levels");

	if (FileExists(g_sLevelsPath))
		g_kvLevels.ImportFromFile(g_sLevelsPath);
	else
		g_kvLevels.ExportToFile(g_sLevelsPath);
}

int GetPlayerLevel(int client)
{
	char auth[32];
	int def = g_cvDefaultLevel.IntValue;

	if (!GetClientAuthId(client, AuthId_SteamID64, auth, sizeof(auth)))
		return def;

	g_kvLevels.Rewind();
	if (!g_kvLevels.JumpToKey(auth))
		return def;

	int level = g_kvLevels.GetNum("level", def);
	g_kvLevels.Rewind();

	if (level < MIN_LEVEL || level > MAX_LEVEL)
		return def;

	return level;
}

bool IsLevelDefined(int client)
{
	char auth[32];
	if (!GetClientAuthId(client, AuthId_SteamID64, auth, sizeof(auth)))
		return false;

	g_kvLevels.Rewind();
	bool found = g_kvLevels.JumpToKey(auth);
	g_kvLevels.Rewind();
	return found;
}

bool SavePlayerLevel(int client, int level)
{
	char auth[32], name[MAX_NAME_LENGTH];
	if (!GetClientAuthId(client, AuthId_SteamID64, auth, sizeof(auth)))
		return false;

	GetClientName(client, name, sizeof(name));

	g_kvLevels.Rewind();
	g_kvLevels.JumpToKey(auth, true);
	g_kvLevels.SetString("name", name); // so para quem le o arquivo
	g_kvLevels.SetNum("level", level);
	g_kvLevels.Rewind();

	return g_kvLevels.ExportToFile(g_sLevelsPath);
}

/* =============================================================================
 * Commands
 * ========================================================================== */

Action Cmd_Shuffle(int client, int args)
{
	StartModeVote(client, Mode_Shuffle);
	return Plugin_Handled;
}

Action Cmd_Sort(int client, int args)
{
	StartModeVote(client, Mode_Sort);
	return Plugin_Handled;
}

Action Cmd_ForceShuffle(int client, int args)
{
	if (CanReorganize(client))
	{
		CPrintToChatAll("%t %t", "Tag", "ForcedShuffle", client);
		ApplyMode(Mode_Shuffle);
	}
	return Plugin_Handled;
}

Action Cmd_ForceSort(int client, int args)
{
	if (CanReorganize(client))
	{
		CPrintToChatAll("%t %t", "Tag", "ForcedSort", client);
		ApplyMode(Mode_Sort);
	}
	return Plugin_Handled;
}

Action Cmd_SetLevel(int client, int args)
{
	if (args < 2)
	{
		CReplyToCommand(client, "%t %t", "Tag", "SetLevelUsage");
		return Plugin_Handled;
	}

	char targetArg[MAX_NAME_LENGTH], levelArg[8];
	GetCmdArg(1, targetArg, sizeof(targetArg));
	GetCmdArg(2, levelArg, sizeof(levelArg));

	int level = StringToInt(levelArg);
	if (level < MIN_LEVEL || level > MAX_LEVEL)
	{
		CReplyToCommand(client, "%t %t", "Tag", "SetLevelUsage");
		return Plugin_Handled;
	}

	int target = FindTarget(client, targetArg, true, false);
	if (target <= 0)
		return Plugin_Handled;

	if (!SavePlayerLevel(target, level))
	{
		CReplyToCommand(client, "%t %t", "Tag", "SetLevelFailed");
		return Plugin_Handled;
	}

	CReplyToCommand(client, "%t %t", "Tag", "SetLevelDone", target, level);
	LogAction(client, target, "\"%L\" set the shuffle level of \"%L\" to %d", client, target, level);
	return Plugin_Handled;
}

Action Cmd_Levels(int client, int args)
{
	int players[MAX_TEAM_SIZE * 2], teams[MAX_TEAM_SIZE * 2];
	int count = CollectPlayers(players, teams);

	int sum[4];
	for (int team = TEAM_SURVIVOR; team <= TEAM_INFECTED; team++)
	{
		CReplyToCommand(client, "%t %t", "Tag", team == TEAM_SURVIVOR ? "LevelsSurvivors" : "LevelsInfected");

		for (int i = 0; i < count; i++)
		{
			if (teams[i] != team)
				continue;

			int level = GetPlayerLevel(players[i]);
			sum[team] += level;

			if (IsLevelDefined(players[i]))
				CReplyToCommand(client, "%t", "LevelsLine", players[i], level);
			else
				CReplyToCommand(client, "%t", "LevelsLineDefault", players[i], level);
		}
	}

	CReplyToCommand(client, "%t %t", "Tag", "LevelsTotals", sum[TEAM_SURVIVOR], sum[TEAM_INFECTED]);
	return Plugin_Handled;
}

Action Cmd_ReloadLevels(int client, int args)
{
	LoadLevels();
	CReplyToCommand(client, "%t %t", "Tag", "LevelsReloaded");
	return Plugin_Handled;
}

/* =============================================================================
 * Conditions
 * ========================================================================== */

int TeamSize()
{
	int size = FindConVar("survivor_limit").IntValue;
	return size > MAX_TEAM_SIZE ? MAX_TEAM_SIZE : size;
}

bool IsGameNotStarted()
{
	if (!g_bAllowed)
		return false;

	if (GameRules_GetProp("m_bInSecondHalfOfRound"))
		return false;

	return L4D2Direct_GetVSCampaignScore(0) == 0 && L4D2Direct_GetVSCampaignScore(1) == 0;
}

// Coleta os humanos nos times. Retorna a quantidade.
int CollectPlayers(int players[MAX_TEAM_SIZE * 2], int teams[MAX_TEAM_SIZE * 2])
{
	int count = 0;
	for (int i = 1; i <= MaxClients && count < MAX_TEAM_SIZE * 2; i++)
	{
		if (!IsClientInGame(i) || IsFakeClient(i))
			continue;

		int team = GetClientTeam(i);
		if (team != TEAM_SURVIVOR && team != TEAM_INFECTED)
			continue;

		players[count] = i;
		teams[count] = team;
		count++;
	}
	return count;
}

bool AreTeamsFull()
{
	int size = TeamSize();
	if (size < 2)
		return false;

	int players[MAX_TEAM_SIZE * 2], teams[MAX_TEAM_SIZE * 2];
	int count = CollectPlayers(players, teams);

	int sur = 0, inf = 0;
	for (int i = 0; i < count; i++)
	{
		if (teams[i] == TEAM_SURVIVOR) sur++;
		else inf++;
	}

	return sur == size && inf == size;
}

// Mensagem de erro para quem chamou; true se pode reorganizar agora.
bool CanReorganize(int client)
{
	if (TeamSize() < 2)
	{
		CReplyToCommand(client, "%t %t", "Tag", "NotOneVsOne");
		return false;
	}
	if (!IsGameNotStarted())
	{
		CReplyToCommand(client, "%t %t", "Tag", "GameStarted");
		return false;
	}
	if (g_bMixInProgress)
	{
		CReplyToCommand(client, "%t %t", "Tag", "MixInProgress");
		return false;
	}
	if (g_bApplying)
	{
		CReplyToCommand(client, "%t %t", "Tag", "Applying");
		return false;
	}
	if (!AreTeamsFull())
	{
		CReplyToCommand(client, "%t %t", "Tag", "TeamsNotFull", TeamSize(), TeamSize());
		return false;
	}
	return true;
}

/* =============================================================================
 * Vote
 * ========================================================================== */

void StartModeVote(int client, ShuffleMode mode)
{
	if (client == 0)
	{
		ReplyToCommand(client, "[Shuffle] In-game only. Use sm_fshuffle / sm_fsort.");
		return;
	}

	int team = GetClientTeam(client);
	if (team != TEAM_SURVIVOR && team != TEAM_INFECTED)
	{
		CPrintToChat(client, "%t %t", "Tag", "SpectatorCannot");
		return;
	}

	if (!CanReorganize(client))
		return;

	if (g_hVote != null || IsBuiltinVoteInProgress())
	{
		CPrintToChat(client, "%t %t", "Tag", "VoteInProgress");
		return;
	}

	if (CheckBuiltinVoteDelay() > 0)
	{
		CPrintToChat(client, "%t %t", "Tag", "VoteWait", CheckBuiltinVoteDelay());
		return;
	}

	int players[MAX_TEAM_SIZE * 2], teams[MAX_TEAM_SIZE * 2];
	g_iVoteEligible = CollectPlayers(players, teams);

	g_hVote = CreateBuiltinVote(VoteActionHandler, BuiltinVoteType_Custom_YesNo,
		BuiltinVoteAction_Cancel | BuiltinVoteAction_VoteEnd | BuiltinVoteAction_End);
	if (g_hVote == null)
		return;

	char title[128];
	FormatEx(title, sizeof(title), "%T", mode == Mode_Shuffle ? "VoteTitleShuffle" : "VoteTitleSort", LANG_SERVER);
	SetBuiltinVoteArgument(g_hVote, title);
	SetBuiltinVoteInitiator(g_hVote, client);
	SetBuiltinVoteResultCallback(g_hVote, VoteResultHandler);
	g_eVoteMode = mode;

	if (!DisplayBuiltinVote(g_hVote, players, g_iVoteEligible, g_cvVoteDuration.IntValue))
	{
		delete g_hVote;
		g_hVote = null;
		return;
	}

	CPrintToChatAll("%t %t", "Tag", mode == Mode_Shuffle ? "VoteStartedShuffle" : "VoteStartedSort", client);
	// voto do autor um instante depois (evita a votacao abrir e fechar no mesmo tick)
	CreateTimer(0.5, Timer_InitiatorVote, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
}

Action Timer_InitiatorVote(Handle timer, int userid)
{
	int client = GetClientOfUserId(userid);
	if (client > 0 && IsClientInGame(client) && g_hVote != null && IsBuiltinVoteInProgress())
		FakeClientCommand(client, "Vote Yes");
	return Plugin_Stop;
}

void VoteActionHandler(Handle vote, BuiltinVoteAction action, int param1, int param2)
{
	switch (action)
	{
		case BuiltinVoteAction_End:
		{
			if (vote == g_hVote)
				g_hVote = null;
			delete vote;
		}
		case BuiltinVoteAction_Cancel:
		{
			DisplayBuiltinVoteFail(vote, view_as<BuiltinVoteFailReason>(param1));
		}
	}
}

void VoteResultHandler(Handle vote, int num_votes, int num_clients, const int[][] client_info, int num_items, const int[][] item_info)
{
	int yes = 0;
	for (int i = 0; i < num_items; i++)
	{
		if (item_info[i][BUILTINVOTEINFO_ITEM_INDEX] == BUILTINVOTES_VOTE_YES)
		{
			yes = item_info[i][BUILTINVOTEINFO_ITEM_VOTES];
			break;
		}
	}

	// maioria de todos os jogadores dos times (nao so de quem votou)
	if (yes * 2 <= g_iVoteEligible)
	{
		DisplayBuiltinVoteFail(vote, BuiltinVoteFail_Loses);
		return;
	}

	if (!IsGameNotStarted() || g_bMixInProgress || !AreTeamsFull())
	{
		DisplayBuiltinVoteFail(vote, BuiltinVoteFail_Generic);
		CPrintToChatAll("%t %t", "Tag", "VoteConditionsChanged");
		return;
	}

	char msg[64];
	FormatEx(msg, sizeof(msg), "%T", "VotePassed", LANG_SERVER);
	DisplayBuiltinVotePass(vote, msg);
	ApplyMode(g_eVoteMode);
}

void CancelOurVote()
{
	if (g_hVote != null && IsBuiltinVoteInProgress())
		CancelBuiltinVote();
}

/* =============================================================================
 * Team building
 * ========================================================================== */

// Gera todas as divisoes (bitmask: bit i = jogador i vai para o "lado A").
// Com 2N jogadores fixa o jogador 0 no lado A para nao contar cada divisao duas vezes.
void ApplyMode(ShuffleMode mode)
{
	int players[MAX_TEAM_SIZE * 2], teams[MAX_TEAM_SIZE * 2];
	int count = CollectPlayers(players, teams);
	int size = count / 2;

	int levels[MAX_TEAM_SIZE * 2];
	int currentMask = 0;
	for (int i = 0; i < count; i++)
	{
		levels[i] = GetPlayerLevel(players[i]);
		if (teams[i] == teams[0])
			currentMask |= (1 << i);
	}

	ArrayList candidates = new ArrayList();
	int bestDiff = 9999;

	for (int mask = 0; mask < (1 << count); mask++)
	{
		if (!(mask & 1) || BitCount(mask) != size || mask == currentMask)
			continue;

		if (mode == Mode_Shuffle)
		{
			candidates.Push(mask);
			continue;
		}

		int sumA = 0, sumB = 0;
		for (int i = 0; i < count; i++)
		{
			if (mask & (1 << i)) sumA += levels[i];
			else sumB += levels[i];
		}

		int diff = sumA > sumB ? sumA - sumB : sumB - sumA;
		if (diff < bestDiff)
		{
			bestDiff = diff;
			candidates.Clear();
		}
		if (diff == bestDiff)
			candidates.Push(mask);
	}

	if (mode == Mode_Sort)
	{
		// se a divisao atual ja e a melhor possivel, nao mexe
		int curDiff = MaskDiff(currentMask, levels, count);
		if (curDiff <= bestDiff || candidates.Length == 0)
		{
			delete candidates;
			CPrintToChatAll("%t %t", "Tag", "AlreadyBalanced", curDiff);
			return;
		}
	}

	if (candidates.Length == 0)
	{
		delete candidates;
		return;
	}

	int chosen = candidates.Get(GetRandomInt(0, candidates.Length - 1));
	delete candidates;

	// lado A vai para sobreviventes ou infectados (sorteio)
	int teamA = GetRandomInt(0, 1) ? TEAM_SURVIVOR : TEAM_INFECTED;
	int teamB = teamA == TEAM_SURVIVOR ? TEAM_INFECTED : TEAM_SURVIVOR;

	g_iApplyCount = count;
	for (int i = 0; i < count; i++)
	{
		g_iApplyUserId[i] = GetClientUserId(players[i]);
		g_iApplyTeam[i] = (chosen & (1 << i)) ? teamA : teamB;
	}

	if (mode == Mode_Sort)
		CPrintToChatAll("%t %t", "Tag", "SortDone", MaskDiff(chosen, levels, count));
	else
		CPrintToChatAll("%t %t", "Tag", "ShuffleDone");

	StartApply();
}

int MaskDiff(int mask, const int[] levels, int count)
{
	int sumA = 0, sumB = 0;
	for (int i = 0; i < count; i++)
	{
		if (mask & (1 << i)) sumA += levels[i];
		else sumB += levels[i];
	}
	return sumA > sumB ? sumA - sumB : sumB - sumA;
}

int BitCount(int value)
{
	int n = 0;
	while (value)
	{
		n += value & 1;
		value >>= 1;
	}
	return n;
}

/* =============================================================================
 * Applying the new teams
 * ========================================================================== */

void StartApply()
{
	g_bApplying = true;
	g_iApplyRetries = 0;

	// 1) quem muda de time vai primeiro para espectador (libera as vagas)
	for (int i = 0; i < g_iApplyCount; i++)
	{
		int client = GetClientOfUserId(g_iApplyUserId[i]);
		if (client > 0 && IsClientInGame(client) && GetClientTeam(client) != g_iApplyTeam[i])
			ChangeClientTeam(client, TEAM_SPECTATOR);
	}

	// 2) depois de um instante, coloca cada um no time novo
	CreateTimer(0.3, Timer_AssignTeams, _, TIMER_FLAG_NO_MAPCHANGE);
}

Action Timer_AssignTeams(Handle timer)
{
	if (!g_bApplying)
		return Plugin_Stop;

	for (int i = 0; i < g_iApplyCount; i++)
	{
		int client = GetClientOfUserId(g_iApplyUserId[i]);
		if (client <= 0 || !IsClientInGame(client) || GetClientTeam(client) == g_iApplyTeam[i])
			continue;

		MoveToTeam(client, g_iApplyTeam[i]);
	}

	CreateTimer(0.5, Timer_VerifyTeams, _, TIMER_FLAG_NO_MAPCHANGE);
	return Plugin_Stop;
}

Action Timer_VerifyTeams(Handle timer)
{
	if (!g_bApplying)
		return Plugin_Stop;

	bool allOk = true;
	for (int i = 0; i < g_iApplyCount; i++)
	{
		int client = GetClientOfUserId(g_iApplyUserId[i]);
		if (client > 0 && IsClientInGame(client) && GetClientTeam(client) != g_iApplyTeam[i])
			allOk = false;
	}

	if (!allOk && ++g_iApplyRetries <= 3)
	{
		CreateTimer(0.3, Timer_AssignTeams, _, TIMER_FLAG_NO_MAPCHANGE);
		return Plugin_Stop;
	}

	g_bApplying = false;

	if (!allOk)
	{
		CPrintToChatAll("%t %t", "Tag", "ApplyFailed");
		return Plugin_Stop;
	}

	AnnounceTeams();
	return Plugin_Stop;
}

void MoveToTeam(int client, int team)
{
	if (team != TEAM_SURVIVOR)
	{
		ChangeClientTeam(client, team);
		return;
	}

	// sobrevivente: assume um bot sobrevivente livre
	if (FindSurvivorBot() <= 0)
		return;

	int flags = GetCommandFlags("sb_takecontrol");
	SetCommandFlags("sb_takecontrol", flags & ~FCVAR_CHEAT);
	FakeClientCommand(client, "sb_takecontrol");
	SetCommandFlags("sb_takecontrol", flags);
}

int FindSurvivorBot()
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && IsFakeClient(i) && GetClientTeam(i) == TEAM_SURVIVOR && IsPlayerAlive(i))
			return i;
	}
	return -1;
}

void AnnounceTeams()
{
	char sur[256], inf[256], name[MAX_NAME_LENGTH];

	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || IsFakeClient(i))
			continue;

		int team = GetClientTeam(i);
		if (team != TEAM_SURVIVOR && team != TEAM_INFECTED)
			continue;

		GetClientName(i, name, sizeof(name));
		if (team == TEAM_SURVIVOR)
			Format(sur, sizeof(sur), "%s%s%s", sur, sur[0] ? ", " : "", name);
		else
			Format(inf, sizeof(inf), "%s%s%s", inf, inf[0] ? ", " : "", name);
	}

	CPrintToChatAll("%t %t", "Tag", "NewSurvivors", sur);
	CPrintToChatAll("%t %t", "Tag", "NewInfected", inf);
}
