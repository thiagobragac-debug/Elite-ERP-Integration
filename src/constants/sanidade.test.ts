import { describe, expect, it } from 'vitest';
import {
  TIPOS_MANEJO,
  TIPOS_MANEJO_FORM,
  ehProcedimento,
  tiposDeManejoForm,
  criaReforco,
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

describe('criaReforco: o campo só aparece onde o reforço nasce (G19)', () => {
  it('registro novo de vacina já feita e confirmação de um agendado', () => {
    expect(criaReforco('vacina', 'REALIZADO')).toBe(true);
    expect(criaReforco('VACINA', 'REALIZADO', 'PENDENTE')).toBe(true);
  });
  it('não aparece ao agendar, ao editar o que já foi feito nem em outro tipo', () => {
    expect(criaReforco('vacina', 'PENDENTE')).toBe(false);
    expect(criaReforco('vacina', 'PENDENTE', 'PENDENTE')).toBe(false);
    expect(criaReforco('vacina', 'REALIZADO', 'REALIZADO')).toBe(false);
    expect(criaReforco('vermifugo', 'REALIZADO')).toBe(false);
  });
});

describe('manejos da tropa', () => {
  it('casco e dentes só aparecem na tropa, e são serviço sem carrinho obrigatório', () => {
    const nomes = (e?: string | null) => tiposDeManejoForm(e).map((t) => t.value);
    expect(nomes(null)).toEqual(TIPOS_MANEJO_FORM.map((t) => t.value));
    expect(nomes('bovino')).not.toContain('casco');
    expect(nomes('equino')).toEqual(expect.arrayContaining(['vacina', 'casco', 'dentes']));
    expect([ehProcedimento('CASCO'), ehProcedimento('cirurgia'), ehProcedimento('vacina')]).toEqual(
      [true, true, false]
    );
  });
});
