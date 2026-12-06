import { describe, it, expect } from 'vitest';
import { motivoPastoBloqueado } from './LocationSection';

function dataRelativa(dias: number): string {
  const d = new Date();
  d.setDate(d.getDate() + dias);
  const mm = String(d.getMonth() + 1).padStart(2, '0');
  const dd = String(d.getDate()).padStart(2, '0');
  return `${d.getFullYear()}-${mm}-${dd}`;
}

describe('motivoPastoBloqueado', () => {
  it('libera pasto ausente ou sem restrição', () => {
    expect(motivoPastoBloqueado(undefined)).toBeNull();
    expect(motivoPastoBloqueado({ status: 'grazing' })).toBeNull();
    expect(motivoPastoBloqueado({ status: 'resting' })).toBeNull();
  });

  it('bloqueia pasto em reforma', () => {
    expect(motivoPastoBloqueado({ status: 'em_reforma' })).toBe('está em reforma');
  });

  it('bloqueia pasto em carência de adubação', () => {
    const motivo = motivoPastoBloqueado({
      status: 'grazing',
      data_ultima_fertilizacao: dataRelativa(-5),
    });
    expect(motivo).toMatch(/carência de adubação/);
    expect(motivo).toMatch(/25 dia/);
  });

  it('bloqueia pasto em carência de produto (herbicida/defensivo)', () => {
    const motivo = motivoPastoBloqueado({ status: 'grazing', carencia_ate: dataRelativa(7) });
    expect(motivo).toMatch(/carência de produto/);
  });

  it('libera pasto cuja carência já terminou', () => {
    expect(
      motivoPastoBloqueado({ status: 'grazing', data_ultima_fertilizacao: dataRelativa(-40) })
    ).toBeNull();
    expect(motivoPastoBloqueado({ status: 'grazing', carencia_ate: dataRelativa(-1) })).toBeNull();
  });
});
