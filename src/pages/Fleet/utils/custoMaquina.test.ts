import { describe, expect, it } from 'vitest';
import { dicaCustoMaquina, diaMes, textoCustoMaquina, textoMotivoSemCusto } from './custoMaquina';

// Exemplo do achado FRO-01: trator de R$ 300.000, leituras 1.000 h / 1.100 h / 1.200 h,
// abastecimentos de R$ 1.200, R$ 3.600 e R$ 3.600 → combustível do trecho R$ 7.200 ÷ 200 h = R$ 36/h.
const comCusto = {
  custo_por_unidade: 85.32,
  combustivel: 7200,
  manutencao: 0,
  depreciacao: 9863.01,
  uso: 200,
  leituras: 3,
  dias_trecho: 60,
  data_ini_trecho: '2026-10-10',
  data_fim_trecho: '2026-12-09',
  motivo_sem_custo: null,
};

describe('textos do custo por hora/km', () => {
  it('mostra o custo com a unidade', () => {
    expect(textoCustoMaquina(comCusto, 'h').replace(/\s/g, ' ')).toBe('R$ 85,32/h');
  });

  it('sem custo mostra "Sem dados de uso suficientes"', () => {
    expect(
      textoCustoMaquina({ custo_por_unidade: null, motivo_sem_custo: 'POUCAS_LEITURAS' }, 'h')
    ).toBe('Sem dados de uso suficientes');
    expect(textoCustoMaquina(undefined, 'km')).toBe('Sem dados de uso suficientes');
  });

  it('a dica traz o período do trecho e a conta do período', () => {
    const d = dicaCustoMaquina(comCusto, 'h').replace(/\s/g, ' ');
    expect(d).toContain('Entre 10/10 e 09/12');
    expect(d).toContain('combustível R$ 7.200,00');
    expect(d).toContain('sobre 200 h de uso');
  });

  it('explica cada motivo de não haver custo', () => {
    expect(
      textoMotivoSemCusto({ motivo_sem_custo: 'POUCAS_LEITURAS', leituras: 2 }, 'h')
    ).toContain('ao menos 3 abastecimentos');
    expect(
      textoMotivoSemCusto({ motivo_sem_custo: 'TRECHO_CURTO', dias_trecho: 12 }, 'h')
    ).toContain('12 dia(s)');
    expect(textoMotivoSemCusto({ motivo_sem_custo: 'USO_BAIXO', uso: 30 }, 'h')).toContain('50 h');
    expect(textoMotivoSemCusto({ motivo_sem_custo: 'USO_BAIXO', uso: 300 }, 'km')).toContain(
      '1.000 km'
    );
  });

  it('diaMes não desloca o dia pelo fuso', () => {
    expect(diaMes('2026-12-01')).toBe('01/12');
    expect(diaMes(null)).toBe('');
  });
});
