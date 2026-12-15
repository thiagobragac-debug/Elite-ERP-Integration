import { describe, expect, it } from 'vitest';
import { lerDados, montarMensagem } from '../../supabase/functions/market-coleta-alerta/aviso';

describe('e-mail de falha da coleta (MER-05)', () => {
  it('diz o dia e os indicadores que faltam', () => {
    const m = montarMensagem({
      dia: '2026-12-15',
      faltando: ['boi_gordo_cepea', 'milho_cepea'],
      falhas_seguidas: 2,
    });
    expect(m.assunto).toBe('Coleta de cotações com falha: 15/12/2026');
    expect(m.texto).toContain('Sem a cotação de 15/12/2026: Boi gordo, Milho.');
    expect(m.texto).toContain('Saúde do Sistema');
    expect(m.html).toContain('<p>Sem a cotação de 15/12/2026: Boi gordo, Milho.</p>');
  });
  it('sem indicador faltando, conta as coletas seguidas sem sucesso', () => {
    const m = montarMensagem({ dia: '2026-12-15', faltando: [], falhas_seguidas: 3 });
    expect(m.texto).toContain('3 coletas seguidas não trouxeram a cotação de 15/12/2026.');
  });
  it('lê o corpo do agendador e descarta o que não é indicador conhecido', () => {
    expect(
      lerDados({ dia: '2026-12-15', faltando: ['milho_cepea', 'x<script>'], falhas_seguidas: 2 })
    ).toEqual({ dia: '2026-12-15', faltando: ['milho_cepea'], falhas_seguidas: 2 });
    expect(lerDados({ dia: '15/12/2026' })).toBeNull();
    expect(lerDados(null)).toBeNull();
    expect(lerDados({ dia: '2026-12-15' })).toEqual({
      dia: '2026-12-15',
      faltando: [],
      falhas_seguidas: 0,
    });
  });
});
