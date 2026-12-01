/*
 * L4D2 Ban Guard
 *
 * 1) Persiste os bans: o motor so grava banned_ip.cfg / banned_user.cfg quando alguem roda
 *    "writeip" / "writeid", e o server.cfg faz isso so no boot. Um ban feito depois
 *    (RCON hacking com sv_rcon_banpenalty 0, ou "banid" no console) seria perdido no restart.
 *    Este plugin roda writeip + writeid a cada mapa e a cada l4d2_ban_guard_save_interval s.
 *
 * 2) Ban pela conta, nao pelo texto: STEAM_0:Y:Z e STEAM_1:Y:Z sao a MESMA conta
 *    (o primeiro digito e so o "universo"). A conta e o numero Z*2 + Y. Este plugin le os
 *    bans permanentes do banned_user.cfg, converte cada um para esse numero e expulsa
 *    quem entrar com uma conta banida, qualquer que seja o formato usado no ban.
 *    Atencao: STEAM_x:0:Z e STEAM_x:1:Z sao contas DIFERENTES.
 *
 * 3) Historico IP -> conta Steam (data/ip_history.txt, logs/ip_history.log) e !iplookup <ip>,
 *    para cruzar IPs (ex.: tentativas de RCON, que so mostram o IP) com quem ja jogou.
 */

#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>

#define PLUGIN_VERSION "1.1"

ConVar g_cvSaveInterval;
Handle g_hSaveTimer;
StringMap g_hBannedAccounts;
char g_sHistoryPath[PLATFORM_MAX_PATH];
char g_sLogPath[PLATFORM_MAX_PATH];

public Plugin myinfo =
{
	name = "L4D2 Ban Guard",
	author = "vann09",
	description = "Persists bans, enforces SteamID bans by account number and keeps an IP -> Steam history",
	version = PLUGIN_VERSION,
	url = ""
};

public void OnPluginStart()
{
	g_cvSaveInterval = CreateConVar("l4d2_ban_guard_save_interval", "300", "Seconds between writeip/writeid saves (0 = only on map start)", FCVAR_NONE, true, 0.0);
	g_cvSaveInterval.AddChangeHook(OnIntervalChanged);

	g_hBannedAccounts = new StringMap();

	BuildPath(Path_SM, g_sHistoryPath, sizeof(g_sHistoryPath), "data/ip_history.txt");
	BuildPath(Path_SM, g_sLogPath, sizeof(g_sLogPath), "logs/ip_history.log");

	RegAdminCmd("sm_iplookup", Cmd_IpLookup, ADMFLAG_BAN, "sm_iplookup <ip> - Steam accounts that already connected from this IP");
	RegAdminCmd("sm_banguard_reload", Cmd_Reload, ADMFLAG_BAN, "Reload the banned accounts from banned_user.cfg");

	LoadBannedAccounts();
	StartSaveTimer();
}

void OnIntervalChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
	StartSaveTimer();
}

void StartSaveTimer()
{
	delete g_hSaveTimer;

	float interval = g_cvSaveInterval.FloatValue;
	if (interval > 0.0)
		g_hSaveTimer = CreateTimer(interval, Timer_Save, _, TIMER_REPEAT);
}

public void OnMapStart()
{
	SaveBans();
}

Action Timer_Save(Handle timer)
{
	SaveBans();
	return Plugin_Continue;
}

void SaveBans()
{
	ServerCommand("writeip; writeid");
	// o writeid roda no proximo frame; le o arquivo atualizado logo depois
	CreateTimer(1.0, Timer_Reload, _, TIMER_FLAG_NO_MAPCHANGE);
}

Action Timer_Reload(Handle timer)
{
	LoadBannedAccounts();
	return Plugin_Stop;
}

Action Cmd_Reload(int client, int args)
{
	int count = LoadBannedAccounts();
	ReplyToCommand(client, "[SM] %d contas banidas carregadas do banned_user.cfg.", count);
	return Plugin_Handled;
}

// ---------------------------------------------------------------------------
// Ban pela conta (numero), independente do formato STEAM_0 / STEAM_1 / [U:1:N]
// ---------------------------------------------------------------------------

int LoadBannedAccounts()
{
	g_hBannedAccounts.Clear();

	File file = OpenFile("cfg/banned_user.cfg", "r");
	if (file == null)
		return 0;

	char line[128], parts[3][64], key[16];
	while (file.ReadLine(line, sizeof(line)))
	{
		TrimString(line);
		// "banid <minutos> <id>" - so bans permanentes (0)
		if (ExplodeString(line, " ", parts, sizeof(parts), sizeof(parts[])) < 3)
			continue;
		if (!StrEqual(parts[0], "banid", false) || StringToInt(parts[1]) != 0)
			continue;

		int account = SteamIdToAccount(parts[2]);
		if (account > 0)
		{
			IntToString(account, key, sizeof(key));
			g_hBannedAccounts.SetValue(key, true);
		}
	}
	delete file;

	return g_hBannedAccounts.Size;
}

// STEAM_X:Y:Z -> Z*2+Y ; [U:1:N] -> N ; 0 se nao reconhecer
int SteamIdToAccount(const char[] id)
{
	if (StrContains(id, "STEAM_", false) == 0)
	{
		char parts[3][16];
		if (ExplodeString(id[6], ":", parts, sizeof(parts), sizeof(parts[])) != 3)
			return 0;
		return StringToInt(parts[2]) * 2 + StringToInt(parts[1]);
	}

	if (StrContains(id, "[U:1:", false) == 0)
		return StringToInt(id[5]);

	return 0;
}

public void OnClientAuthorized(int client, const char[] auth)
{
	if (IsFakeClient(client))
		return;

	int account = GetSteamAccountID(client);
	if (account > 0)
	{
		char key[16];
		IntToString(account, key, sizeof(key));
		bool dummy;
		if (g_hBannedAccounts.GetValue(key, dummy))
		{
			char ip[32];
			GetClientIP(client, ip, sizeof(ip));
			LogToFileEx(g_sLogPath, "BLOQUEADO conta banida %s (STEAM_1:%d:%d) \"%N\" ip %s", auth, account & 1, account >> 1, client, ip);
			KickClient(client, "Você está banido deste servidor");
			return;
		}
	}

	RecordIpHistory(client, auth);
}

// ---------------------------------------------------------------------------
// Historico IP -> Steam
// ---------------------------------------------------------------------------

void RecordIpHistory(int client, const char[] auth)
{
	char ip[32], steamId[32], name[MAX_NAME_LENGTH], date[32];
	if (!GetClientIP(client, ip, sizeof(ip)))
		return;
	if (!GetClientAuthId(client, AuthId_Steam2, steamId, sizeof(steamId)))
		strcopy(steamId, sizeof(steamId), auth);

	GetClientName(client, name, sizeof(name));
	FormatTime(date, sizeof(date), "%Y-%m-%d %H:%M");

	KeyValues kv = new KeyValues("ip_history");
	kv.ImportFromFile(g_sHistoryPath);

	kv.JumpToKey(ip, true);
	kv.JumpToKey(steamId, true);
	kv.SetString("name", name);
	kv.SetString("last", date);
	if (kv.GetNum("count") == 0)
		kv.SetString("first", date);
	kv.SetNum("count", kv.GetNum("count") + 1);

	kv.Rewind();
	kv.ExportToFile(g_sHistoryPath);
	delete kv;

	LogToFileEx(g_sLogPath, "%s | %s | %s", ip, steamId, name);
}

Action Cmd_IpLookup(int client, int args)
{
	if (args < 1)
	{
		ReplyToCommand(client, "[SM] Uso: sm_iplookup <ip>  (aceita o inicio do IP, ex.: 186.214.)");
		return Plugin_Handled;
	}

	char query[32];
	GetCmdArg(1, query, sizeof(query));

	KeyValues kv = new KeyValues("ip_history");
	kv.ImportFromFile(g_sHistoryPath);

	int found = 0;
	char ip[32], steamId[32], name[MAX_NAME_LENGTH], first[32], last[32];

	if (kv.GotoFirstSubKey())
	{
		do
		{
			kv.GetSectionName(ip, sizeof(ip));
			if (StrContains(ip, query) != 0)
				continue;

			if (kv.GotoFirstSubKey())
			{
				do
				{
					kv.GetSectionName(steamId, sizeof(steamId));
					kv.GetString("name", name, sizeof(name));
					kv.GetString("first", first, sizeof(first));
					kv.GetString("last", last, sizeof(last));
					ReplyToCommand(client, "[SM] %s  %s  \"%s\"  conexoes: %d  (%s ate %s)", ip, steamId, name, kv.GetNum("count"), first, last);
					found++;
				}
				while (kv.GotoNextKey());
				kv.GoBack();
			}
		}
		while (kv.GotoNextKey());
	}
	delete kv;

	if (found == 0)
		ReplyToCommand(client, "[SM] Nenhum jogador conectou a partir de \"%s\".", query);

	return Plugin_Handled;
}
