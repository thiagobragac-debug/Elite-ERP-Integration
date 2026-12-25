import { readFileSync } from 'node:fs';
import { describe, expect, it, vi } from 'vitest';
import { arquivosDoCodigo } from '../arquivosDoCodigo';

vi.mock('../../lib/supabase', () => ({ supabase: {} }));

import { menuItems } from '../../components/Sidebar/Sidebar';
import { COMMANDS } from '../../components/Navigation/CommandPalette';

// Defeitos achados ao escrever o manual, em 24/12/2026. Cada trava vale para o tipo, não para o lugar.
describe('travas do manual', () => {
  it('a busca rápida conhece todas as telas do menu', () => {
    const daBusca = new Set(COMMANDS.map((c) => c.path));
    const doMenu = menuItems.flatMap((m) => (m.subItems ?? []).map((s) => s.href));
    expect(doMenu.filter((h) => !daBusca.has(h))).toEqual([]);
  });

  it('filtro "diferente de" não descarta em silêncio a linha com o campo vazio', () => {
    // No banco, vazio não é "diferente de X": a linha some. Use .or('campo.is.null,campo.neq.X').
    const achados = arquivosDoCodigo('src').filter(
      (a) =>
        !/\.test\./.test(a) &&
        /\.neq\('(origem|observacao|motivo|centro_custo|finalidade|origem_modulo)'|\.not\('(origem|observacao|motivo|centro_custo|descricao)', 'i?like'/.test(
          readFileSync(a, 'utf8')
        )
    );
    expect(achados).toEqual([]);
  });

  it('expressão de dígitos não perde a barra', () => {
    const achados = arquivosDoCodigo('src').filter(
      (a) => !/\.test\./.test(a) && /\/[dDsw]\/|\(d\{\d/.test(readFileSync(a, 'utf8'))
    );
    expect(achados).toEqual([]);
  });

  it('campo com letra clara própria cuida do fundo ao ser selecionado e sob o mouse', () => {
    // A regra geral do sistema pinta esses campos com o fundo do tema: letra branca some no claro.
    const achados = arquivosDoCodigo('src')
      .filter((a) => /\.(css|tsx)$/.test(a) && !/\.test\./.test(a))
      .flatMap((a) => {
        const texto = readFileSync(a, 'utf8');
        const fundoEm = (classe: string, estado: string) =>
          new RegExp(`\\.${classe}:${estado}[^{}]*\\{[^}]*background`).test(texto);
        return [...texto.matchAll(/\.([\w-]*(?:input|campo|codigo)) \{([^}]*)\}/g)]
          .filter(([, , corpo]) => /(^|[;\s])color: ?(#fff|white|#f8fafc)/i.test(corpo))
          .filter(([, classe]) => !fundoEm(classe, 'hover') || !fundoEm(classe, 'focus'))
          .map(([, classe]) => `${a} .${classe}`);
      });
    expect(achados).toEqual([]);
  });

  it('dia sem hora não é comparado com a hora de agora: o que vence hoje ainda não venceu', () => {
    const dia =
      '(?:data_vencimento|data_validade|validade|vencimento|previsao_entrega|data_prevista|data_entrega\\w*|data_limite|data_fim)';
    const dentro = `new Date\\((?:\\w+[!?]?\\.)*${dia}\\)(?:\\.getTime\\(\\))?`;
    const agora = '(?:new Date\\(\\)|Date\\.now\\(\\)|agora|now)';
    const errado = new RegExp(`${dentro}\\s*[<>]=?\\s*${agora}|${agora}\\s*[<>]=?\\s*${dentro}`);
    expect(errado.test('new Date(item.data_validade) < new Date()')).toBe(true);
    const achados = arquivosDoCodigo('src').filter(
      (a) => !/\.test\./.test(a) && errado.test(readFileSync(a, 'utf8'))
    );
    expect(achados).toEqual([]);
  });

  it('serviço do servidor não leva e-mail pessoal', () => {
    const achados = arquivosDoCodigo('supabase/functions').filter((a) =>
      /@(gmail|hotmail|outlook|yahoo)\./i.test(readFileSync(a, 'utf8'))
    );
    expect(achados).toEqual([]);
  });

  it('arroba na tela usa o rendimento configurado, não um número fixo', () => {
    const fixo = /\*\s*0\.5\d?\)?\s*\/\s*15/;
    expect(fixo.test('(Number(peso) * 0.52) / 15')).toBe(true);
    const achados = arquivosDoCodigo('src').filter(
      (a) => !/\.test\./.test(a) && fixo.test(readFileSync(a, 'utf8'))
    );
    expect(achados).toEqual([]);
  });
});
