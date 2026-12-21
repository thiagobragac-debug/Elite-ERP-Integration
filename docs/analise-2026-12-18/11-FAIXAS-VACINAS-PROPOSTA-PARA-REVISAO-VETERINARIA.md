# Faixas de aplicação de vacinas — proposta inicial para revisão veterinária

**Status: rascunho. NADA aqui vale até o veterinário responsável conferir cada linha com a bula do fabricante e a norma vigente.**
Os valores abaixo são pontos de partida comuns no Brasil, escritos de memória técnica geral, sem consulta à bula de produto algum.

| Vacina (nome contém) | Sexo | Idade mín. (meses) | Idade máx. (meses) | Não aplicar em prenha | Observação para o veterinário |
|---|---|---|---|---|---|
| Brucelose B19 | só fêmeas | 3 | 8 | não | Regra do PNCEBT: bezerras de 3 a 8 meses. Confirmar na norma atual. |
| Brucelose RB51 | só fêmeas | 8 | — | **sim** (confirmar) | Usada em fêmeas acima de 8 meses ou não vacinadas antes; avaliar prenhez com a bula. |
| Raiva | qualquer | 3 | — | não | Primovacinação com reforço em ~30 dias; conferir bula. |
| Clostridioses / Polivalente | qualquer | 3 (ou 4, conforme bula) | — | não | Idade da 1ª dose varia por fabricante. |
| Botulismo | qualquer | 4 | — | não | Conferir bula. |
| Carbúnculo sintomático | qualquer | 3 a 4 | — | não | Conferir bula. |
| IBR / BVD / Leptospirose (reprodutiva) | qualquer | 6 | — | **sim** se a vacina for de vírus vivo modificado | Depende do tipo de vacina (viva x inativada): só o veterinário define. |
| Aftosa | — | — | — | — | **Não preencher faixa**: verificar se a vacinação ainda é exigida na região, pois o país avançou para status de livre sem vacinação. Confirmar na norma vigente. |

## Como aplicar
1. O veterinário confere/corrige a tabela acima.
2. Cadastro manual: Estoque > produto > "Faixa de aplicação" (serve para qualquer cliente).
3. Em lote (opcional): script `docs/analise-2026-12-18/aplicar-faixas-vacinas.sql`, **escrito mas não executado**, com os valores já conferidos. Só preenche produtos sem faixa e só do tenant informado.
