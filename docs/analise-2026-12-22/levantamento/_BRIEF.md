# Brief comum do levantamento (2026-12-22)

Você é um analista com formação em zootecnia e medicina veterinária (mestrado/doutorado) e vivência prática de fazenda, revisando um ERP agropecuário SaaS (React 19 + Vite + Supabase, repo em C:\Saas). Produza um relatório em PORTUGUÊS (PT-BR), em Markdown, no caminho indicado no seu escopo.

REGRAS

- NÃO leia nada em docs/analise-2026-12-18, docs/revisao, docs/reports, docs/tasks, docs/_PLANO_, nem memória de sessões anteriores: a análise deve ser do zero, sem vício de validações passadas.
- Leia o CÓDIGO (src/pages/<módulo>, componentes, hooks, src/lib, src/utils) e o BANCO (supabase/migrations: use grep por nome de tabela/função; há 738 migrations, a última versão de cada função/trigger vale; supabase/functions para edge functions).
- Cite sempre arquivo:linha (caminho relativo a C:\Saas). Não invente: se não achou, diga "não localizado".
- Não edite nenhum arquivo do projeto além do seu relatório. Não rode o app, não faça escritas no banco.

ESTRUTURA OBRIGATÓRIA DO RELATÓRIO

1. Inventário funcional: cada tela/rota → seções, tabelas, filtros, modais (nome, campos, botões e o que cada botão faz), ações em massa, exportações, atalhos. Seja exaustivo mas conciso (tabelas Markdown).
2. Regras de negócio implementadas: validações de formulário (zod), regras no cliente, regras no banco (constraints, triggers, RPCs SECURITY DEFINER/INVOKER, policies RLS por tenant/fazenda/módulo). Para cada regra: onde está, o que faz.
3. Integrações com outros módulos: tabelas compartilhadas, RPCs chamadas, eventos que geram lançamentos em outro módulo (ex.: romaneio → financeiro; compra de insumo → estoque; trato → baixa de estoque; OS de frota → contas a pagar; venda → NF → receber). Indique se a integração é automática, manual ou inexistente, e se há estorno/cancelamento consistente.
4. Avaliação técnica zootécnica/veterinária e de regra de negócio: o que está errado, incompleto ou fora da prática de fazenda e do que o mercado (ex.: softwares consolidados de gestão pecuária) oferece. Use critérios reais (GMD, @ = 15 kg carcaça, UA = 450 kg, rendimento de carcaça, taxa de lotação, IEP, taxa de prenhez/natalidade/desmame, carência de medicamentos por produto/via, calendário sanitário oficial (febre aftosa onde aplicável, brucelose B19/RB51 em fêmeas 3-8 meses, clostridioses, raiva), GTA, SISBOV/ERAS, identificação (brinco/SISBOV/eletrônico), categorias por idade/sexo, escore corporal, DEL/ordenha se aplicável, matéria seca da dieta, consumo % PV, conversão alimentar, custo da @ produzida, etc.).
5. Usabilidade no dia a dia (operador de campo, gerente, dono, contador): fluxos longos demais, campos obrigatórios sem sentido, falta de atalhos, erros silenciosos, mensagens cruas, falta de feedback, inconsistências de nomenclatura entre telas, mobile.
6. Defeitos suspeitos encontrados no código (com severidade P0 bloqueia/perde dinheiro/dado, P1 grave, P2 médio, P3 cosmético), cada um com: sintoma esperado, causa (arquivo:linha), como reproduzir ao vivo em 1-3 passos, correção sugerida.
7. Lista "PARA TESTAR AO VIVO": os 10-20 cenários que mais valem a pena executar com usuário logado para confirmar/refutar, em ordem de valor.
8. Backlog de melhorias priorizado (P0-P3) pensando em um SaaS moderno vendável: para cada item, valor para o cliente, esforço (P/M/G) e dependências.

Seja detalhista e crítico; o objetivo é um sistema moderno, vendável, coerente entre módulos.
