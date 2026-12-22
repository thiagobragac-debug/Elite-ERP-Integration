# Publicar e testar no celular (modo sem sinal)

## Antes de publicar (só o dono)

Definir no serviço de hospedagem, antes de compilar:

| Variável | Para quê |
|---|---|
| `VITE_SUPABASE_URL`, `VITE_SUPABASE_ANON_KEY` | Banco (chave *publishable*). Obrigatórias. |
| `VITE_PRIVACY_EMAIL` | E-mail do encarregado de dados (LGPD). Sem ele a compilação é recusada. |
| `VITE_SITE_URL` | Endereço público (ex.: `https://www.seudominio.com.br`), para SEO. |

- Endereço com **HTTPS** (sem isso o celular não guarda o app).
- Qualquer caminho deve entregar o `index.html` (no Cloudflare Pages, `public/_redirects` já faz isso).

## Teste no celular (10 minutos)

Use uma conta de teste, não a de produção.

1. Com sinal: abrir o site, entrar e adicionar à tela inicial.
2. Abrir **Bovinocultura > Modo Campo** e tocar em **Preparar para o campo** (menu). Esperar "Pronto".
3. Ligar o **modo avião** e **fechar o app** por completo.
4. Abrir de novo pela tela inicial. Esperado: Modo Campo abre em poucos segundos, com "Você está offline".
5. Fazer um lançamento de cada: Pesar, Mover de pasto, Nasceu, Morreu, Apartar, Vacinar/Tratar, Cocho. Cada um deve dizer que ficou guardado.
6. Fechar o app de novo, reabrir ainda em modo avião: o contador de envios pendentes continua lá.
7. Desligar o modo avião. Esperado: os envios somem da fila; conferir cada um no computador, **uma vez só**.
8. Repetir os passos 3 e 4 no dia seguinte (login já vencido): o app deve abrir do mesmo jeito.

Se algo falhar, anote a tela, a hora e o texto que apareceu (se houver "recusado", copie o motivo).
