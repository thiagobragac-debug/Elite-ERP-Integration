import { describe, expect, it } from 'vitest';
import { camposEdicaoMaquina } from './manutencaoFrota';

describe('camposEdicaoMaquina', () => {
  it('grava propriedade e telemetria e nunca o medidor', () => {
    const c = camposEdicaoMaquina({
      nome: 'T1',
      categoria: 'Trator',
      ano_fabricacao: '2020',
      propriedade: 'Alugado',
      telemetry_provider: 'JDLink',
      telemetry_id: 'abc',
      horimetro_inicial: '999',
    });
    expect(c.propriedade).toBe('Alugado');
    expect(c.telemetry_provider).toBe('JDLink');
    expect(c.telemetry_id).toBe('abc');
    expect(c.tipo).toBe('Trator');
    expect(c.ano).toBe(2020);
    expect('horimetro_atual' in c).toBe(false);
    expect('categoria' in c).toBe(false);
    expect('intervalo_revisao' in c).toBe(false);
  });
  it('usa padrões quando vazio', () => {
    const c = camposEdicaoMaquina({ nome: 'T2' });
    expect(c.propriedade).toBe('Próprio');
    expect(c.telemetry_provider).toBe('Nenhum');
    expect(c.telemetry_id).toBeNull();
  });
  it('faixas do alerta de consumo: só gravam quando o formulário traz o campo; vazio volta ao padrão', () => {
    expect('consumo_alerta_alto_pct' in camposEdicaoMaquina({ nome: 'T3' })).toBe(false);
    const padrao = camposEdicaoMaquina({
      nome: 'T3',
      consumo_alerta_atencao_pct: '',
      consumo_alerta_alto_pct: '',
    });
    expect(padrao.consumo_alerta_atencao_pct).toBe(10);
    expect(padrao.consumo_alerta_alto_pct).toBe(20);
    const apertada = camposEdicaoMaquina({
      nome: 'T3',
      consumo_alerta_atencao_pct: '5',
      consumo_alerta_alto_pct: '8',
    });
    expect(apertada.consumo_alerta_atencao_pct).toBe(5);
    expect(apertada.consumo_alerta_alto_pct).toBe(8);
  });
  it('faixa de consumo alto nunca fica abaixo da de atenção', () => {
    const c = camposEdicaoMaquina({
      nome: 'T4',
      consumo_alerta_atencao_pct: '30',
      consumo_alerta_alto_pct: '10',
    });
    expect(c.consumo_alerta_alto_pct).toBe(30);
  });
});
