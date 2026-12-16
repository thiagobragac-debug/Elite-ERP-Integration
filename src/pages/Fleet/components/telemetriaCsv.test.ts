import { describe, expect, it } from 'vitest';
import { lerTelemetriaCsv } from './telemetriaCsv';

const maquinas = [
  { id: 'm1', nome: 'Trator Azul', patrimonio: 'TR-01' },
  { id: 'm2', nome: 'Colhedora', patrimonio: null },
];

describe('telemetria por CSV', () => {
  it('leituras consecutivas viram apontamentos com medidor inicial e final', () => {
    const r = lerTelemetriaCsv(
      'maquina;data;leitura\nTrator Azul;01/12/2026;100\nTrator Azul;02/12/2026;108,5\nTrator Azul;03/12/2026;1.000,0',
      maquinas
    );
    expect(r.avisos).toEqual([]);
    expect(r.apontamentos.map((a) => [a.data, a.medidor_inicial, a.medidor_final])).toEqual([
      ['2026-12-02', 100, 108.5],
      ['2026-12-03', 108.5, 1000],
    ]);
  });
  it('aceita patrimônio, vírgula como separador e ordena por data', () => {
    const r = lerTelemetriaCsv(
      'patrimonio,data,leitura\nTR-01,2026-12-02,20\nTR-01,2026-12-01,10',
      maquinas
    );
    expect(r.apontamentos).toHaveLength(1);
    expect(r.apontamentos[0]).toMatchObject({
      maquina_id: 'm1',
      medidor_inicial: 10,
      medidor_final: 20,
    });
  });
  it('máquina desconhecida, leitura que não cresce e cabeçalho errado geram aviso', () => {
    const r = lerTelemetriaCsv(
      'maquina;data;leitura\nFantasma;01/12/2026;1\nColhedora;01/12/2026;50\nColhedora;02/12/2026;40',
      maquinas
    );
    expect(r.apontamentos).toEqual([]);
    expect(r.avisos).toHaveLength(2);
    expect(lerTelemetriaCsv('a;b\n1;2', maquinas).avisos[0]).toMatch(/Cabeçalho/);
  });
});
