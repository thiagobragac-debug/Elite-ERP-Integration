import { describe, it, expect } from 'vitest';
import { paginarExportacao } from './paginarExportacao';

const base = Array.from({ length: 3500 }, (_, i) => i);
const pagina = async (p: number, t: number) => ({ data: base.slice((p - 1) * t, p * t) });

describe('exportação de relatórios (FRO-18)', () => {
  it('exporta 3.500 linhas apesar do teto de 1.000 por consulta', async () => {
    expect((await paginarExportacao(pagina)).data).toHaveLength(3500);
  });
  it('avisa quando para no limite, e só quando sobra linha (REL-11)', async () => {
    const cortado = await paginarExportacao(pagina, 2000);
    expect(cortado.data).toHaveLength(2000);
    expect(cortado.truncado).toBe(true);
    const exato = await paginarExportacao(
      async (p, t) => ({ ...(await pagina(p, t)), totalCount: 3500 }),
      3500
    );
    expect(exato.data).toHaveLength(3500);
    expect(exato.truncado).toBe(false);
    expect((await paginarExportacao(pagina)).truncado).toBe(false);
  });
  it('não repete quando o relatório ignora a página', async () => {
    const r = await paginarExportacao(async () => ({ data: base.slice(0, 1000) }));
    expect(r.data).toHaveLength(1000);
  });
  it('erro no meio não gera arquivo incompleto', async () => {
    const r = await paginarExportacao(async (p, t) => ({
      ...(await pagina(p, t)),
      error: p === 2 ? 'falhou' : null,
    }));
    expect(r.data).toHaveLength(0);
    expect(r.error).toBe('falhou');
  });
});
