# PCT-12 — conferência final item a item (17/12/2026)

Refeita no código e no banco de 17/12, não copiada do que foi visto antes. Tela: servidor 5180 (main), login de administrador; "simulado" = perfil trocado só na aba.

**A** visto na tela · **B** só SQL ou teste automático · **C** não feito · **D** depende do dono

## Achados do pacote

| ID            | Critério de aceite                              | Situação                             | Prova                                                                                                                                                                                                    |
| ------------- | ----------------------------------------------- | ------------------------------------ | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| INT-06        | Rebanho do painel = animais vivos               | **A**                                | Painel, hub e Assinatura mostraram 4; banco na rodada anterior: painel, `get_animal_stats` e SELECT = 7. O animal em embarque, que antes divergia, foi unificado pelo PCT-38                             |
| INT-06        | Recebido e resultado certos                     | **A**                                | Resultado do Mês −R$ 36.369 = coluna dez/26 da DRE (−36.369,05); Saldo R$ 15.835 = soma das contas (15.834,56)                                                                                           |
| INT-06        | Nenhuma consulta a tabela inexistente           | **A**                                | Painel sem erro                                                                                                                                                                                          |
| REL-03.1      | Só rebanho ativo                                | **A**                                | Idem INT-06                                                                                                                                                                                              |
| REL-03.2      | ECC da fonte real                               | **A** vazio · **B** regra            | Não há escore lançado; o cartão diz isso. Filtro "só quem está no rebanho" no código                                                                                                                     |
| REL-03.3 e .4 | "EBITDA" e "Fluxo de Caixa" trocados            | **A**                                | Resultado do Mês e Saldo em Caixa                                                                                                                                                                        |
| REL-03.5      | Diesel pelos abastecimentos                     | **A**                                | 550 L em 15/12; hoje sem abastecimento                                                                                                                                                                   |
| REL-03.6      | Meta de GMD do lote, ou "defina a meta"         | **A** sem meta · **B** valor do lote | **Estava errado** (0,80 fixo); corrigido em 2f5de7fb. Na tela: "Defina a meta no lote ou no Studio". A média dos lotes só por teste: nenhum lote com meta tem animal hoje. Já na main                    |
| REL-03.6      | Peso-alvo do cadastro; sem texto "IA"           | **B** peso · **A** texto             | O código lê o parâmetro da fazenda (500 kg no banco); sem lote com duas pesagens, o peso não aparece na tela hoje                                                                                        |
| REL-03.7      | Mortalidade e custo por @                       | **A**                                | Mortalidade 25,0%; custo da @ produzida R$ 15 em 15/12, hoje sem base                                                                                                                                    |
| REL-03.8      | Lotação em UA/ha                                | **A**                                | 0,07 UA/ha                                                                                                                                                                                               |
| REL-03.9      | Permissão                                       | **A** simulado · **B** servidor      |                                                                                                                                                                                                          |
| VIVO-01       | 1 dia de trato = "Sem base"                     | **A**                                | Nutrição mostra "Sem base" e o que falta                                                                                                                                                                 |
| VIVO-01       | 30 dias, 9 kg MS, ganho 1,2 = 7,5               | **B**                                | Cenário SQL: 7,50. Nunca houve trato e pesagem suficientes para ver um valor na tela                                                                                                                     |
| NUT-03        | Sal fora da conversão e do consumo              | **A** vazio · **B** valor            | Cenário: 7,5 não muda com sal; suplemento 100 g/cab/dia                                                                                                                                                  |
| REL-01        | Cada cartão abre o que promete                  | **A**                                | 28 relatórios abertos (19 do PCT-12, 9 novos do PCT-35), título e colunas conferidos. Vazios hoje por falta de dado: Confinamento, Financiamentos, os 5 da Frota, Pedidos de Compra e Contratos de Venda |
| REL-01        | Contagem por categoria; sem selo de integridade | **A**                                | 5 + 11 + 5 + 2 + 4 + 1 = 28                                                                                                                                                                              |

## Demais pedidos do pacote

| Item                                                 | Situação                        | Prova                                                                                                                                                                                                                                 |
| ---------------------------------------------------- | ------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| RPCs quebradas removidas (2) e sem uso removidas (7) | **B**                           | As 9 não existem mais no banco; nenhuma tela reclama                                                                                                                                                                                  |
| Leitura por módulo nas RPCs de indicador             | **B** servidor · **A** simulado | Cenário 63/0 no banco de hoje                                                                                                                                                                                                         |
| Fazenda em GMD por lote e linha do tempo             | **B**                           | Mesmo cenário                                                                                                                                                                                                                         |
| Plano com "Pecuária" vê relatórios e cartões         | **B**                           | Teste automático. O cliente de teste não tem esse plano                                                                                                                                                                               |
| 12b: armazenamento                                   | **A**                           | 0 → 293 KB → 0 com anexo de teste, em 16/12                                                                                                                                                                                           |
| 12b: cartão Animais da Assinatura                    | **A**                           | 4 na Assinatura, no painel e no hub                                                                                                                                                                                                   |
| 12c: REB-32 etapa 1                                  | **A** simulado · **B** servidor | Cenário 42/0 no banco de hoje                                                                                                                                                                                                         |
| 12d: REB-32 etapa 2                                  | **A** simulado · **B** servidor | Cenário 44/0 no banco de hoje                                                                                                                                                                                                         |
| 12d: busca de animal e lote na saída de insumo       | **A**                           | Acha lote e animal vivo, não lista abatido                                                                                                                                                                                            |
| Aviso de Termos legível no tema escuro               | **A** simulado                  | Aviso aberto no tema escuro: contraste 17,1:1 (antes 1,0:1)                                                                                                                                                                           |
| 12e: REB-32 etapa 3 (40 tabelas)                     | **A** simulado · **B** servidor | Aplicada em 17/12 pela sessão principal, com ok do dono. 41 políticas no banco; cenário 72/0 com a regra valendo, sem ensaio. Telas de Pecuária abrem com administrador e com perfil só Pecuária; só Compras recebe "Acesso Restrito" |
| 12e: auditoria por módulo                            | **A** simulado · **B** servidor | Aplicada junto. Administrador abre a Auditoria; só Compras e só Pecuária recebem "Acesso Restrito"                                                                                                                                    |

## Não feito (C), e para onde vai

- Auditoria não separa por fazenda: usuário restrito a uma fazenda, com Pecuária, vê registros das outras. Já era assim. Precisa de pacote próprio.
- Tabelas fora do rebanho ainda abertas a qualquer login da empresa (Frota, notas fiscais, períodos contábeis, configuração fiscal): pacote próprio.
- Conferência na tela com um usuário limitado de verdade: rotas feitas nos perfis Financeiro e compras e Comercial (abaixo). Faltam o perfil Rebanho, a busca de animal na saída de estoque e a lista de Notas Fiscais com a fazenda Santa Clara selecionada.

## Achado na conferência, de outro pacote

- **Vendas > Notas Fiscais de Saída não carrega** (cartões vazios, lista sem linhas). A 20270403250000 (PCT-35b) criou `notas_saida.transportadora_id`, segunda ligação com `parceiros`, e o servidor responde 300 (PGRST201). Correção: em `src/pages/Sales/Invoices.tsx:164`, trocar `parceiros(nome)` por `parceiros!notas_saida_cliente_id_fkey(nome)`. **Corrigido na main** (conferido no código).

## Usuários restritos reais, no servidor (17/12/2026)

Leitura com o usuário e o perfil de cada um, dentro de transação desfeita ao final. "ZZ Descartavel Rebanho" passou pelos quatro primeiros perfis; "ZZ Teste Restrito" é o de Frota. Nenhum viu linha de outro cliente.

| Perfil                                  | Tabelas do rebanho                                                                                                                          | Auditoria                                                       |
| --------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------- |
| Rebanho, leitura e escrita / só leitura | Vê todas as que têm dados, na sua fazenda                                                                                                   | Só rebanho e o que a pessoa fez                                 |
| Financeiro e compras                    | Só animais, lotes, compras de gado, embarques e histórico de movimentação. Pesagens 0 de 20, tratos 0 de 3, sanidade 0 de 12, dietas 0 de 6 | Só financeiro, compras e fiscal                                 |
| Comercial e mercado                     | Só animais, lotes, compras de gado e embarques                                                                                              | Só vendas, contratos, hedge e mercado. **Sem contas bancárias** |
| Frota sem logística                     | Só animais, lotes, pastos, compras de gado, embarques (sem os animais do embarque) e histórico                                              | Só frota                                                        |

## Usuário restrito real, na tela (17/12/2026, varredura rodada pela sessão do PCT-04)

**ZZ Financeiro e compras:** as 11 rotas deram o esperado, sem tela quebrada. Painel com Saldo em Caixa e sem rebanho; Contas a Pagar, Contas a Receber, DRE, Pedidos e Fornecedores abrem; Relatórios mostra 14 (Financeiro 11, Suprimentos 2, Governança 1); Bovinocultura (3 telas) e Auditoria dão "Acesso Restrito".

- A tela estava na fazenda "(teste removido - ignorar) ZZO", por isso títulos zerados e DRE de −R$ 1.441. Confere com o banco dessa fazenda. Na Santa Clara, o banco entrega a esse perfil os 7 títulos a pagar e 2 a receber pendentes.
- O erro 400 no console do painel é, pelo que foi reproduzido no banco, a recusa de `get_certificados_digitais` a quem não pode ver certificados. O menu trata como zero; não afeta a tela.
- Não conferido na tela: conteúdo do sino, "Resultado por Lote Vendido" e "Log de Auditoria" abertos com esse perfil.

**ZZ Comercial e mercado leitura:** as rotas deram o esperado, sem tela quebrada. Painel sem rebanho e sem caixa; Pedidos de Venda, Notas Fiscais (sem o erro 300) e Mercado abrem; Relatórios mostra só 4 de Vendas & CRM; Animais, Contas a Pagar, Painel de Estoque e Auditoria dão "Acesso Restrito".

- A API lê 3 notas e a tela mostrou nenhuma. As 3 são da Santa Clara; a explicação provável é a tela estar ainda na fazenda ZZO, como no perfil anterior. **A fazenda selecionada não foi confirmada**, então a lista de notas fica pendente.
- Não conferido: "Vendas de Gado por Comprador" aberto com esse perfil.
