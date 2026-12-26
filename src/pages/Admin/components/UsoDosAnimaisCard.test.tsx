import { render, screen } from '@testing-library/react';
import { describe, expect, it } from 'vitest';
import { linhasDeAnimais } from '../../../hooks/useLimiteAnimais';
import { rotuloExcedenteAddon } from '../../../utils/addons';
import { rotuloExcedente } from '../../../utils/trocaDePlano';
import { UsoDosAnimaisCard } from './UsoDosAnimaisCard';

const gado = { criacao: 'bovinos', nome: 'Bovinos', incluida: true, limite: 500, atual: 120 };

describe('UsoDosAnimaisCard', () => {
  it('com uma criação só, não aparece', () => {
    const { container } = render(
      <UsoDosAnimaisCard linhas={linhasDeAnimais({ criacoes: [gado] })} />
    );
    expect(container.innerHTML).toBe('');
  });

  it('uma linha por criação: cheia, sem limite e fora do plano', () => {
    render(
      <UsoDosAnimaisCard
        linhas={linhasDeAnimais({
          criacoes: [
            gado,
            { criacao: 'bufalos', nome: 'Búfalos', incluida: true, limite: 100, atual: 100 },
            { criacao: 'tropa', nome: 'Tropa', incluida: true, limite: 0, atual: 7 },
            { criacao: 'ovinos_caprinos', nome: 'Ovinos', incluida: false, limite: 0, atual: 3 },
          ],
        })}
      />
    );
    expect(screen.getByText('120 de 500')).toBeTruthy();
    expect(screen.getByText('100 de 100 · limite atingido')).toBeTruthy();
    expect(screen.getByText('7 em uso · sem limite no seu plano')).toBeTruthy();
    expect(screen.getByText('3 · o seu plano não inclui esta criação')).toBeTruthy();
    expect(screen.getAllByRole('progressbar')).toHaveLength(3);
  });
});

describe('excesso na troca de plano e no adicional', () => {
  it('gado continua com o texto de sempre; outra criação diz o nome', () => {
    const e = { recurso: 'animais', uso: 60, limite: 50 };
    expect(rotuloExcedente(e)).toBe('Você tem 60 animais; o plano permite 50.');
    expect(rotuloExcedente({ ...e, nome: 'Tropa' })).toBe(
      'Você tem 60 animais em Tropa; o plano permite 50.'
    );
    expect(rotuloExcedente({ ...e, limite: 0, nome: 'Tropa' })).toContain('não inclui');
    expect(rotuloExcedenteAddon({ ...e, nome: 'Tropa' })).toContain('60 animais em Tropa');
  });
});
