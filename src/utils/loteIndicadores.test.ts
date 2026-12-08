import { describe, it, expect } from 'vitest';
import { calcularIndicadoresLote, type InsumosLote } from './loteIndicadores';

const HOJE = '2026-12-06';

const base: InsumosLote = {
  status: 'ATIVO',
  capacidade: 100,
  data_inicio: '2026-09-07',
  data_fim_prevista: '2027-01-15',
  gmd_alvo: 1.2,
  peso_alvo: 520,
  quantidade_animais: 80,
  peso_medio: 420,
  gmds: [1.1, 1.3, 1.2],
  animais_em_carencia: 0,
};

const textos = (l: InsumosLote) => calcularIndicadoresLote(l, HOJE).alertas.map((a) => a.texto);

describe('calcularIndicadoresLote', () => {
  it('calcula GMD real, dias em uso e dias restantes', () => {
    const r = calcularIndicadoresLote(base, HOJE);
    expect(r.gmd_real).toBeCloseTo(1.2, 5);
    expect(r.dias_em_uso).toBe(90);
    expect(r.dias_restantes).toBe(40);
  });

  it('projeta a data do peso-alvo pelo GMD real', () => {
    // faltam 100 kg a 1,2 kg/dia = 84 dias (arredonda para cima)
    expect(calcularIndicadoresLote(base, HOJE).projecao_peso_alvo).toBe('2027-02-28');
  });

  it('projeção é hoje quando já atingiu o peso-alvo', () => {
    expect(calcularIndicadoresLote({ ...base, peso_medio: 530 }, HOJE).projecao_peso_alvo).toBe(
      HOJE
    );
  });

  it('sem GMD real não há projeção', () => {
    expect(calcularIndicadoresLote({ ...base, gmds: [] }, HOJE).projecao_peso_alvo).toBeNull();
  });

  it('lote saudável não tem alerta de nível danger/warning', () => {
    const r = calcularIndicadoresLote({ ...base, data_fim_prevista: '2027-04-01' }, HOJE);
    expect(r.alertas.filter((a) => a.nivel !== 'info')).toEqual([]);
  });

  it('superlotado é danger e vem primeiro', () => {
    const r = calcularIndicadoresLote({ ...base, quantidade_animais: 120 }, HOJE);
    expect(r.alertas[0]).toEqual({ nivel: 'danger', texto: 'Superlotado: 120 de 100 cab.' });
  });

  it('lotação acima de 90% é warning', () => {
    expect(textos({ ...base, quantidade_animais: 95, data_fim_prevista: '2027-04-01' })).toContain(
      'Lotação em 95% da capacidade'
    );
  });

  it('ciclo vencido é danger', () => {
    const t = textos({ ...base, data_fim_prevista: '2026-12-01' });
    expect(t).toContain('Ciclo previsto terminou há 5 dia(s)');
  });

  it('avisa quando o ciclo termina em até 7 dias', () => {
    expect(textos({ ...base, data_fim_prevista: '2026-12-10' })).toContain(
      'Ciclo termina em 4 dia(s)'
    );
  });

  it('GMD real abaixo de 85% da meta gera warning', () => {
    const t = textos({ ...base, gmds: [0.9, 1.0, 1.0], data_fim_prevista: '2027-06-01' });
    expect(t.some((x) => x.startsWith('GMD real 0,967 abaixo da meta 1,200'))).toBe(true);
  });

  it('GMD dentro da tolerância não alerta', () => {
    const t = textos({ ...base, gmds: [1.05, 1.05], data_fim_prevista: '2027-06-01' });
    expect(t.some((x) => x.startsWith('GMD real'))).toBe(false);
  });

  it('alerta quando a projeção passa do fim previsto além da folga', () => {
    const t = textos({ ...base, gmds: [0.8, 0.8], data_fim_prevista: '2027-01-15' });
    expect(t.some((x) => x.includes('Peso-alvo projetado para'))).toBe(true);
  });

  it('carência, lote vazio e cadastro incompleto são informativos', () => {
    const r = calcularIndicadoresLote(
      {
        ...base,
        animais_em_carencia: 3,
        quantidade_animais: 0,
        capacidade: 0,
        gmd_alvo: 0,
        peso_alvo: 0,
      },
      HOJE
    );
    expect(
      r.alertas.every((a) => a.nivel === 'info' || a.nivel === 'danger' || a.nivel === 'warning')
    ).toBe(true);
    const t = r.alertas.map((a) => a.texto);
    expect(t).toContain('3 animal(is) em carência sanitária (bloqueia embarque)');
    expect(t).toContain('Lote sem animais');
    expect(t).toContain('Cadastro incompleto: defina capacidade, meta de GMD, peso-alvo');
  });

  it('lote que não está ativo não gera alertas operacionais', () => {
    expect(
      calcularIndicadoresLote({ ...base, status: 'ARQUIVADO', quantidade_animais: 500 }, HOJE)
        .alertas
    ).toEqual([]);
  });
});
