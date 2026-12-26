import { fireEvent, render, screen } from '@testing-library/react';
import { MemoryRouter, Route, Routes, useLocation } from 'react-router-dom';
import { describe, expect, it, vi } from 'vitest';

vi.mock('../../lib/supabase', () => ({ supabase: {} }));

import { OQueFazerHoje } from './OQueFazerHoje';

const linha = (n: number, extra: object = {}): any => ({
  chave: `l${n}`,
  icone: 'tratar',
  titulo: `Linha ${n}`,
  detalhe: 'Recria, 2 animais',
  href: '/rebanho/campo?tarefa=tratar',
  ...extra,
});
const Destino = () => <pre>{JSON.stringify(useLocation().state)}</pre>;
const abrir = (p: object) =>
  render(
    <MemoryRouter initialEntries={['/inicio']}>
      <Routes>
        <Route
          path="/inicio"
          element={
            <OQueFazerHoje
              usa
              carregando={false}
              linhas={[]}
              feito=""
              faltou={[]}
              copiaDe={null}
              {...p}
            />
          }
        />
        <Route path="*" element={<Destino />} />
      </Routes>
    </MemoryRouter>
  );

describe('O que fazer hoje', () => {
  it('tocar na linha leva os animais dela para a tarefa', () => {
    const filtro = { titulo: 'Aftosa', ids: ['a1'] };
    abrir({ linhas: [linha(1, { filtro, atraso: 'Venceu ontem' })] });
    expect(screen.getByText('Venceu ontem')).toHaveAttribute('data-atraso');
    fireEvent.click(screen.getByRole('link', { name: /Linha 1/ }));
    expect(screen.getByText(JSON.stringify({ hoje: filtro }))).toBeInTheDocument();
  });

  it('só diz que está tudo feito quando conferiu tudo', () => {
    const { unmount } = abrir({ feito: '3 tratos' });
    expect(screen.getByText('Tudo feito por hoje')).toBeInTheDocument();
    unmount();
    abrir({ feito: '3 tratos', faltou: ['vacinas'] });
    expect(screen.queryByText('Tudo feito por hoje')).toBeNull();
    expect(screen.getByText('Não deu para conferir: vacinas.')).toBeInTheDocument();
    expect(screen.getByText('Já feito hoje: 3 tratos')).toBeInTheDocument();
  });

  it('sem nada lançado nem pendente, não afirma que foi feito', () => {
    abrir({});
    expect(screen.getByText('Nada marcado para hoje')).toBeInTheDocument();
  });

  it('lista comprida mostra cinco e abre o resto num toque', () => {
    abrir({ linhas: [1, 2, 3, 4, 5, 6, 7].map((n) => linha(n)) });
    expect(screen.getAllByRole('link')).toHaveLength(5);
    fireEvent.click(screen.getByRole('button', { name: 'Mostrar mais 2' }));
    expect(screen.getAllByRole('link')).toHaveLength(7);
  });
});
