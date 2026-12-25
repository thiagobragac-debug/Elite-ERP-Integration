import '@testing-library/jest-dom';
import { render, screen } from '@testing-library/react';
import { HardDrive } from 'lucide-react';
import { describe, expect, it } from 'vitest';
import { bytesParaGb, formatarBytes } from '../../../utils/armazenamento';
import { CartaoDeUso } from './CartaoDeUso';

const armazenamento = (bytes: number | null, limite = 5) =>
  render(
    <CartaoDeUso
      label="Armazenamento"
      usado={bytesParaGb(bytes ?? 0)}
      textoUsado={formatarBytes(bytes ?? 0)}
      indisponivel={bytes === null}
      limite={limite}
      icon={HardDrive}
      unidade=" GB"
    />
  );

describe('cartão de uso: armazenamento', () => {
  it('uso pequeno aparece em KB/MB, não como 0 GB', () => {
    armazenamento(6348);
    expect(screen.getByText('6,2 KB/5 GB')).toBeInTheDocument();
    expect(screen.getByText('0% do limite')).toBeInTheDocument();
  });
  it('avisa a partir de 90% do limite (D-09)', () => {
    armazenamento(4.6 * 1024 ** 3);
    expect(screen.getByText(/92% do limite: perto de acabar/)).toBeInTheDocument();
  });
  it('enquanto carrega não afirma zero nem "sem limite"', () => {
    render(
      <CartaoDeUso label="Animais" usado={0} limite={0} icon={HardDrive} unidade="" carregando />
    );
    expect(screen.queryByText('Sem limite no plano')).not.toBeInTheDocument();
    expect(screen.queryByText('0')).not.toBeInTheDocument();
  });
  it('consulta que falhou não vira zero', () => {
    armazenamento(null);
    expect(screen.getByText('—')).toBeInTheDocument();
    expect(screen.getByText('Não foi possível medir agora')).toBeInTheDocument();
  });
});
