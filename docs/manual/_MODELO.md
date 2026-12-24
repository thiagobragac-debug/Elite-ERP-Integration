# Modelo e regras dos manuais (para quem escreve)

Leitor: dono de fazenda, gerente, veterinário, financeiro. Português do Brasil, frases curtas, sem jargão de programação.

Regras:

- Escrever só o que existe hoje no código. Nome de menu, botão e campo **exatamente** como aparece na tela, entre aspas ou em negrito.
- Nada de suposição: o que não deu para confirmar vai em "Limites e pendências".
- Repositório público: sem nome de cliente, e-mail, número interno, senha, chave nem passo a passo de falha de segurança.
- Sem travessão e sem emoji. Tabelas só para dados curtos.
- Não alterar código. Escrever só o arquivo pedido.

Estrutura de cada arquivo:

# Nome do módulo

## O que faz

Um parágrafo e a lista das telas (menu > tela, endereço, para que serve). Quem tem acesso (perfil, plano).

## Antes de começar

Cadastros que precisam existir.

## Como usar

Uma seção por tarefa ("Registrar a chegada de uma compra"): onde clicar, passo a passo numerado, campos obrigatórios, o que o sistema grava, o que ele recusa e por quê, como corrigir ou desfazer.

## Regras de cálculo

Fórmulas usadas (com exemplo numérico curto) e de onde vem cada número.

## O que este módulo envia e recebe de outros

Tabela: ação | módulo que muda | o que muda | como desfazer.

## O que foi testado

Tabela: assunto | como foi conferido | onde está a prova | situação.
Tipos de conferência: teste automático (arquivo .test), cenário de banco (supabase/tests), uso pelas telas na conta de teste (registrado em docs/analise-2026-12-23), nunca testado.
Só marcar "testado" quando a prova foi aberta e cobre o assunto.

## Limites e pendências

O que não faz, o que não foi testado, decisões em aberto.

## Dúvidas comuns

Perguntas reais de quem usa e a resposta.
