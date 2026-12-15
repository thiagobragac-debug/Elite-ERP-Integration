import { describe, expect, it } from 'vitest';
import {
  TIPOS_MANEJO,
  TIPOS_MANEJO_FORM,
  normalizarTipoManejo,
  rotuloTipoManejo,
  valoresDoTipo,
} from './sanidade';

describe('tipos de manejo (SAN-11, fonte única)', () => {
  it('normaliza caixa e sinônimos antigos para a natureza canônica', () => {
    expect(normalizarTipoManejo('VACINA')).toBe('vacina');
    expect(normalizarTipoManejo('Tratamento')).toBe('medicamento');
    expect(normalizarTipoManejo('curativo')).toBe('medicamento');
    expect(normalizarTipoManejo(null)).toBe('');
  });

  it('o filtro de medicamento casa também tratamento e curativo', () => {
    expect(valoresDoTipo('MEDICAMENTO').sort()).toEqual(['curativo', 'medicamento', 'tratamento']);
    expect(valoresDoTipo('vacina')).toEqual(['vacina']);
    expect(valoresDoTipo('')).toEqual([]);
  });

  it('o formulário só oferece naturezas que existem no domínio e exige insumo', () => {
    const todos = TIPOS_MANEJO.map((t) => t.value);
    expect(TIPOS_MANEJO_FORM.every((t) => todos.includes(t.value))).toBe(true);
    expect(TIPOS_MANEJO_FORM.map((t) => t.value)).toEqual([
      'vacina',
      'vermifugo',
      'medicamento',
      'cirurgia',
    ]);
  });

  it('rotula pela fonte única', () => {
    expect(rotuloTipoManejo('vermifugo')).toBe('Vermífugo / antiparasitário');
    expect(rotuloTipoManejo('xyz')).toBe('xyz');
  });
});
