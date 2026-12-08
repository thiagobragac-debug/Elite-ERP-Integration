Título: Bovinocultura: estação de monta, embarque (balança e preço por categoria), compra com detalhe e ajustes de usabilidade

## Resumo
Seis mudanças do módulo Bovinocultura, cada uma em um commit:

- **Embarque:** Destino marcado como obrigatório; peso da balança editável por animal (vira `peso_embarque`); preço por categoria (valor = soma por categoria, preço médio ponderado gravado no campo único, detalhe nas observações).
- **Zootecnia:** peso ajustado aos 205 dias (`pesoAjustado205`) no dossiê do animal.
- **Compras:** detalhe da compra com impressão (texto escapado; valores monetários zerados omitidos).
- **UI:** coluna de ações do `ModernTable` fixa à direita; assistente de compra deixa de espremer o formulário entre 560 e 767 px (critério alinhado ao CSS global).
- **Reprodução:** estação de monta como entidade (tabela `estacoes_monta`, indicadores por estação e painel na aba "Estação de Monta").

## Migration
`supabase/migrations/20261212130000_reproducao_estacoes_de_monta.sql` (tabela, índices e 4 políticas de RLS). **Já aplicada** no banco usado nos testes; é idempotente (`IF NOT EXISTS` / `DROP POLICY IF EXISTS`).

## Verificação (sobre a `origin/main` na hora do envio)
- `tsc --noEmit`: sem erros
- Vitest em `src/utils`, `DataTable` e `Bovinocultura`: 509 testes passando
- ESLint nos arquivos tocados: 0 erros
- Validado ao vivo no navegador (dados de teste criados e removidos): embarque com peso e preço por categoria, detalhe da compra, tabela a 1024 px, assistente a 700/780 px, estação de monta (criar, validações, indicadores, duplicado, excluir)

## Não verificado
Suíte de testes completa, `vite build` de produção, e as telas sobre a base mais nova (a validação visual foi feita antes de reaplicar os commits).
