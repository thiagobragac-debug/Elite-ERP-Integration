import { describe, expect, it } from 'vitest';
import { classificarColeta, lerWidget } from '../../supabase/functions/cepea-widget-scraper/coleta';

const cot = (date: string) => ({ indicator: 'x', date, value: 300 });

describe('coleta de cotações (MER-05)', () => {
  it('lê data e valor do widget', () => {
    const html =
      "document.write('<tr><td><span>14/12/2026</span></td><td>@</td><td>R$ <b>3.691,59</b></td></tr>')";
    expect(lerWidget('bezerro_ms_cepea', html)).toEqual({
      indicator: 'bezerro_ms_cepea',
      date: '2026-12-14',
      value: 3691.59,
    });
    expect(lerWidget('x', '<td>fora do ar</td>')).toBe('sem_tabela');
    expect(lerWidget('x', '<td>14/12/2026</td><td>@</td><td>R$ -</td>')).toBe('valor_invalido');
  });
  it('cotação da véspera não é sucesso', () => {
    const r = classificarColeta(['a', 'b'], [cot('2026-12-14'), cot('2026-12-14')], '2026-12-15');
    expect(r).toMatchObject({ status: 'stale', ok: 0, stale: 2, failed: 0 });
    expect(r.details.a).toMatchObject({ status: 'stale', esperado: '2026-12-15' });
  });
  it('todas em dia, só parte, nenhuma lida', () => {
    const hoje = cot('2026-12-15');
    expect(classificarColeta(['a', 'b'], [hoje, hoje], '2026-12-15').status).toBe('success');
    expect(classificarColeta(['a', 'b'], [hoje, null], '2026-12-15').status).toBe('partial');
    expect(classificarColeta(['a', 'b'], [null, null], '2026-12-15').status).toBe('error');
  });
  it('repescagem: o que já estava em dia conta para o resultado do dia', () => {
    expect(classificarColeta(['a'], [cot('2026-12-14')], '2026-12-15', 3).status).toBe('partial');
  });
});
