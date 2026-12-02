/*
 * L4D2 Vote Pass Fix
 *
 * Problema: o painel das votacoes do builtinvotes (voteboss, shuffle, mix, match...) ficava
 * travado na tela depois de aprovado. O builtinvotes envia o VotePass com o texto generico
 * "#L4D_TargetID_Player" (so "%s1"), e o cliente do L4D2 so fecha o painel quando o VotePass
 * traz um texto de "votacao aprovada" do jogo ("#L4D_vote_passed_..." / "#L4d_vote_vote_passed").
 * O VoteFail nao tem texto e sempre funcionou.
 *
 * Correcao: bloqueia esse VotePass e reenvia (no frame seguinte, para os mesmos jogadores)
 * com "#L4d_vote_vote_passed" ("VOTACAO APROVADA!", traduzido pelo jogo). A frase da
 * votacao (ex.: "Setting Boss Spawns...") vai para o chat desses jogadores.
 */

#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>

#define BUILTINVOTES_ISSUE "#L4D_TargetID_Player"
#define PASSED_ISSUE       "#L4d_vote_vote_passed"

public Plugin myinfo =
{
	name = "L4D2 Vote Pass Fix",
	author = "vann09",
	description = "Fixes builtinvotes vote panels staying on screen after a vote passes",
	version = "1.0",
	url = ""
};

public void OnPluginStart()
{
	HookUserMessage(GetUserMessageId("VotePass"), OnVotePass, true);
}

Action OnVotePass(UserMsg msg_id, BfRead bf, const int[] players, int playersNum, bool reliable, bool init)
{
	int team = bf.ReadByte();
	char issue[64], param[256];
	bf.ReadString(issue, sizeof(issue));
	bf.ReadString(param, sizeof(param));

	// So mexe no VotePass do builtinvotes; votacoes nativas ja usam texto proprio.
	if (!StrEqual(issue, BUILTINVOTES_ISSUE))
		return Plugin_Continue;

	DataPack dp = new DataPack();
	dp.WriteCell(team);
	dp.WriteString(param);
	dp.WriteCell(playersNum);
	for (int i = 0; i < playersNum; i++)
		dp.WriteCell(GetClientUserId(players[i]));

	// Nao da para enviar outra usermessage dentro deste hook.
	RequestFrame(Frame_SendVotePass, dp);
	return Plugin_Handled;
}

void Frame_SendVotePass(DataPack dp)
{
	dp.Reset();
	int team = dp.ReadCell();
	char param[256];
	dp.ReadString(param, sizeof(param));
	int count = dp.ReadCell();

	int[] clients = new int[count];
	int total = 0;
	for (int i = 0; i < count; i++)
	{
		int client = GetClientOfUserId(dp.ReadCell());
		if (client > 0 && IsClientInGame(client) && !IsFakeClient(client))
			clients[total++] = client;
	}
	delete dp;

	if (total == 0)
		return;

	Handle msg = StartMessage("VotePass", clients, total, USERMSG_RELIABLE);
	BfWrite bf = UserMessageToBfWrite(msg);
	bf.WriteByte(team);
	bf.WriteString(PASSED_ISSUE);
	bf.WriteString(param);
	EndMessage();

	if (param[0] != '\0')
	{
		for (int i = 0; i < total; i++)
			PrintToChat(clients[i], "\x04[Votação]\x01 %s", param);
	}
}
