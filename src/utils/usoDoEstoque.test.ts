import { describe, expect, it } from 'vitest';
import { lerUsoDoEstoque, linhasDeUso, temLimite } from './usoDoEstoque';

const base = {
  plano: 'Plano Cria',
  depositos: { usados: 1, limite: 3, aviso: false },
  produtos: { usados: 100, limite: 300, aviso: false },
};

describe('lerUsoDoEstoque', () => {
  it('lê a resposta da função', () => {
    expect(lerUsoDoEstoque(base)?.depositos).toEqual({ usados: 1, limite: 3, aviso: false });
  });
  it('devolve null para resposta vazia ou incompleta', () => {
    expect(lerUsoDoEstoque(null)).toBeNull();
    expect(lerUsoDoEstoque({ plano: 'x' })).toBeNull();
  });
  it('números inválidos viram zero', () => {
    const r = lerUsoDoEstoque({ depositos: { usados: 'a', limite: -2 }, produtos: {} });
    expect(r?.depositos).toEqual({ usados: 0, limite: 0, aviso: false });
  });
});

describe('linhasDeUso', () => {
  it('uso normal mostra só "X de Y"', () => {
    const [dep, prod] = linhasDeUso(lerUsoDoEstoque(base)!);
    expect(dep.situacao).toBe('ok');
    expect(dep.texto).toBe('1 de 3');
    expect(prod.percentual).toBe(33);
  });
  it('a partir de 90% avisa e convida a mudar de plano', () => {
    const uso = lerUsoDoEstoque({ ...base, depositos: { usados: 9, limite: 10, aviso: true } })!;
    const dep = linhasDeUso(uso)[0];
    expect(dep.situacao).toBe('aviso');
    expect(dep.texto).toContain('Mude de plano');
  });
  it('no limite diz que o novo cadastro está bloqueado', () => {
    const uso = lerUsoDoEstoque({ ...base, produtos: { usados: 300, limite: 300, aviso: true } })!;
    const prod = linhasDeUso(uso)[1];
    expect(prod.situacao).toBe('cheio');
    expect(prod.percentual).toBe(100);
    expect(prod.texto).toContain('bloqueados');
  });
  it('acima do limite (cadastros antigos) não passa de 100%', () => {
    const uso = lerUsoDoEstoque({ ...base, depositos: { usados: 7, limite: 3, aviso: true } })!;
    expect(linhasDeUso(uso)[0].percentual).toBe(100);
  });
  it('limite 0 é ilimitado e não aparece como barra cheia', () => {
    const uso = lerUsoDoEstoque({ ...base, depositos: { usados: 5, limite: 0, aviso: false } })!;
    expect(linhasDeUso(uso)[0].situacao).toBe('ilimitado');
    expect(linhasDeUso(uso)[0].texto).toContain('sem limite');
  });
});

describe('temLimite', () => {
  it('false quando o plano não limita nada', () => {
    const uso = lerUsoDoEstoque({
      depositos: { usados: 4, limite: 0 },
      produtos: { usados: 9, limite: 0 },
    })!;
    expect(temLimite(uso)).toBe(false);
    expect(temLimite(lerUsoDoEstoque(base)!)).toBe(true);
  });
});
