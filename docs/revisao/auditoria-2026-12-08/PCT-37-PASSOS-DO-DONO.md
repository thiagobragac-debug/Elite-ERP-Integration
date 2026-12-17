# PCT-37: o que só o dono pode fazer (passo a passo)

Tudo aqui exige uma chave, uma conta ou a publicação de algo, por isso não foi feito pelo assistente.
Projeto Supabase: `nmirpozhgcoabcjwgvqk`. Nenhum valor secreto está neste arquivo: gere os seus.

## Situação em 16/12/2026 (executado com autorização do dono)

- FEITO: passo 3 (as 3 Edge Functions estão publicadas e ativas: `notify` e `api-v1` com verify_jwt desligado, `saas-gateway-health` com login do dono).
- FEITO: passo 2.4 só do `NOTIFY_CRON_SECRET` (gerado aleatório, gravado na função e no cofre do banco; ninguém precisa saber o valor).
- FEITO: passo 4 (job `notify_avisos` ativo, de hora em hora, no minuto 5).
- AINDA COM VOCÊ: passo 1 (`VITE_PRIVACY_EMAIL`), passo 2.1 a 2.4 só de `EMAIL_API_KEY` e `EMAIL_FROM` (conta e domínio no Resend), e os passos 5 e 6.
- Enquanto `EMAIL_API_KEY` e `EMAIL_FROM` não existirem, o `notify` responde 503 a cada hora e não envia nada (inofensivo). Se você precisar do valor do segredo para chamar a função na mão, gere outro e troque nos dois lugares.

## 1. E-mail do encarregado (LGPD) no build de produção

O build de produção **falha** sem `VITE_PRIVACY_EMAIL` (de propósito: a política de privacidade precisa de um canal real do titular).

1. Escolha o e-mail do encarregado (ex.: `privacidade@seudominio.com.br`) e confirme que alguém lê essa caixa.
2. Cadastre `VITE_PRIVACY_EMAIL` nas variáveis de ambiente de **onde o build é gerado** (painel da hospedagem ou do CI).
   Para testar localmente: `VITE_PRIVACY_EMAIL=privacidade@seudominio.com.br npm run build`.
3. Confira: abra a Política de Privacidade no site publicado e veja se o e-mail aparece.

## 2. Remetente de e-mail (Resend)

1. Crie conta no Resend (https://resend.com), cadastre o domínio de envio e crie os registros DNS que ele pedir no **Registro.br** (o DNS real do domínio é lá).
2. Espere o domínio ficar "Verified" e crie uma API key só de envio.
3. Gere o segredo do agendador (aleatório, guarde):

```powershell
[Convert]::ToBase64String((1..32 | ForEach-Object { Get-Random -Maximum 256 }) -as [byte[]])
```

4. Grave os três segredos nas Edge Functions:

```powershell
npx supabase secrets set --project-ref nmirpozhgcoabcjwgvqk EMAIL_API_KEY="<chave do Resend>" EMAIL_FROM="Tauze <avisos@seudominio.com.br>" NOTIFY_CRON_SECRET="<segredo do passo 3>"
```

## 3. Publicar as 3 Edge Functions

`supabase/config.toml` já marca `notify` e `api-v1` com `verify_jwt = false` (elas são chamadas sem login de usuário). `saas-gateway-health` usa o login do dono (padrão).

```powershell
npx supabase functions deploy notify --project-ref nmirpozhgcoabcjwgvqk
npx supabase functions deploy api-v1 --project-ref nmirpozhgcoabcjwgvqk
npx supabase functions deploy saas-gateway-health --project-ref nmirpozhgcoabcjwgvqk
```

`saas-gateway-health` lê `ASAAS_API_KEY`, `PAGARME_SECRET_KEY` (e `STRIPE_SECRET_KEY`, se houver) dos segredos que já existem para a cobrança. Se algum faltar, o teste mostra o gateway como "não configurado".

## 4. Agendar o envio (notify)

Rode no SQL Editor do Supabase (troque o valor pelo MESMO segredo do passo 2.3). Roda de hora em hora:

```sql
select vault.create_secret('<segredo do passo 2.3>', 'notify_cron_secret');

select cron.unschedule(jobname) from cron.job where jobname = 'notify_avisos';
select cron.schedule('notify_avisos', '5 * * * *', $job$
    select net.http_post(
        url     := 'https://nmirpozhgcoabcjwgvqk.supabase.co/functions/v1/notify',
        headers := jsonb_build_object('Content-Type','application/json',
            'x-cron-secret', (select decrypted_secret from vault.decrypted_secrets where name = 'notify_cron_secret')),
        body    := '{}'::jsonb);
$job$);
```

## 5. Conferir que funcionou

1. Chamada manual (deve devolver um JSON com a contagem de enviados, e não 401/503):

```powershell
curl.exe -s -X POST "https://nmirpozhgcoabcjwgvqk.supabase.co/functions/v1/notify" -H "x-cron-secret: <segredo>" -H "Content-Type: application/json" -d "{}"
```

2. No SQL: `select tipo, destino, enviado_em from notificacoes_enviadas order by 3 desc limit 10;` deve listar os avisos enviados, sem repetir o mesmo aviso.
3. No painel do SaaS, aba Saúde: **Testar conexão dos gateways** deve mostrar o resultado de cada gateway (antes de publicar mostrava "Não foi possível executar o teste").
4. Em Administração > Integrações: crie uma chave, copie o valor e rode `curl.exe -H "x-api-key: <chave>" https://nmirpozhgcoabcjwgvqk.supabase.co/functions/v1/api-v1/animais?limit=5`. Revogue a chave de teste depois.

## 6. Ver na tela o que o dono não enxerga (precisa de usuário de cliente)

O reaceite de termos e o recibo da fatura só aparecem para usuário de **cliente** (o dono é tratado como suporte). Para ver:

1. Entre com um usuário de cliente real ou de teste (o tenant QA `ad7620c4-…` tem usuários de teste; quem não tem senha usa "Esqueci minha senha").
2. **Reaceite:** ao entrar, deve abrir uma janela pedindo o aceite da versão atual dos termos. Depois de aceitar, não deve reaparecer (`select * from termos_aceites;` mostra a linha).
3. **Recibo:** em Administração > Assinatura, numa fatura **paga**, clique em "Visualizar Recibo". Confira número, data de pagamento e os dados da empresa prestadora (preenchidos em SaaS > Identidade Visual).

## 7. Convite do interessado na demonstração (SAAS-21, item 2) — 17/12/2026

Em "Nova demonstração" há o campo opcional "E-mail do interessado". Preenchido, o painel abre uma sessão de suporte curta
para a base (motivo na trilha), convida a pessoa como administradora pela Edge Function `admin-invite-user` e fecha a
sessão. Falha no convite só avisa: a demonstração já foi criada. Não há função nova nem migration; vale o `admin-invite-user`
já publicado (que já aceita `tenant_id` do dono do SaaS com sessão de suporte vigente).

Uso para ver as telas que exigem usuário de cliente (reaceite de termos e recibo da fatura): crie uma demo de teste com um
e-mail que NÃO seja o do login do dono (por exemplo, um alias da sua caixa), defina a senha pelo link recebido e entre. Ao
terminar, exclua a demonstração pelo painel e remova o usuário de teste em Authentication.
