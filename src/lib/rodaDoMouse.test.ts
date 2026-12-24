import { fireEvent } from '@testing-library/react';
import { expect, it } from 'vitest';
import { protegerNumerosDaRoda } from './rodaDoMouse';

it('rolar sobre um campo numérico em foco tira o foco em vez de mudar o valor', () => {
  const parar = protegerNumerosDaRoda();
  document.body.innerHTML = '<input id="n" type="number"><input id="t" type="text">';
  const n = document.getElementById('n')!;
  const t = document.getElementById('t')!;
  n.focus();
  fireEvent.wheel(t);
  expect(document.activeElement).toBe(n);
  fireEvent.wheel(n);
  expect(document.activeElement).not.toBe(n);
  t.focus();
  fireEvent.wheel(t);
  expect(document.activeElement).toBe(t);
  parar();
});
