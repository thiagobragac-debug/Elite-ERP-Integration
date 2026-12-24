import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { arquivosDoCodigo } from '../arquivosDoCodigo';

/**
 * O tema padrão é o escuro. Texto com cor escura fixa (`#1e293b`) sumia em quase toda lista em modo tabela.
 * Cor de texto vem do tema: `hsl(var(--text-main))` ou `hsl(var(--text-muted))`.
 * Ficam de fora as telas que têm fundo claro próprio nos dois temas.
 */
const COM_FUNDO_CLARO_PROPRIO =
  /(App|AuditForm|MovementForm|ContaGuard|CostStatementModal|SupplierNetworkMapModal|CategoryManagement|DeleteDemoModal|DeletePlanModal|SaaSFilterModal|EscolherOrganizacao|FleetFilterModal)\.tsx$/;

describe('texto legível nos dois temas', () => {
  it('nenhuma tela usa cor de texto escura fixa', () => {
    const erradas = arquivosDoCodigo('src')
      .filter(
        (a) => a.endsWith('.tsx') && !a.includes('.test.') && !COM_FUNDO_CLARO_PROPRIO.test(a)
      )
      .flatMap((a) =>
        readFileSync(a, 'utf8')
          .split(/\r?\n/)
          .filter((l) => /(?<![\w-])color:.*'#(0f172a|1e293b|334155|475569)'/i.test(l))
          // escolha de cor junto com o fundo do proprio selo
          .filter((l) => !/background|isDemo \?|escuro \?|marcada \?/.test(l))
          .map((l) => `${a}: ${l.trim()}`)
      );
    expect(erradas).toEqual([]);
  });
});
