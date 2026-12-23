import { render, screen } from '@testing-library/react';
import { describe, expect, it, vi } from 'vitest';
import { iconeDoModulo } from './icones';
import { AntesDepois, FaixaNumeros, Modulos, urlVideoSegura } from './Secoes';

vi.mock('../../../contexts/SystemSettingsContext', () => ({
  useSystemSettings: () => ({ settings: { landing_features: [] } }),
}));

describe('seções da landing', () => {
  it('cita os módulos de primeiro nível do sistema', () => {
    render(<Modulos />);
    const titulos = screen.getAllByRole('heading', { level: 3 }).map((h) => h.textContent);
    for (const modulo of [
      'Bovinocultura',
      'Frota',
      'Compras',
      'Estoque',
      'Financeiro',
      'Vendas',
      'Mercado',
      'Relatórios',
      'LCDPR',
    ]) {
      expect(titulos.join(' | ')).toContain(modulo);
    }
  });

  it('a faixa de fatos usa a contagem real de módulos', () => {
    render(<FaixaNumeros modulos={9} />);
    expect(screen.getByText('9 módulos')).toBeInTheDocument();
    expect(screen.getByText('14 dias de teste')).toBeInTheDocument();
  });

  it('compara planilha e sistema em tabela', () => {
    render(<AntesDepois />);
    expect(screen.getByRole('columnheader', { name: 'No Tauze' })).toBeInTheDocument();
    expect(screen.getByRole('rowheader', { name: 'Custo por arroba' })).toBeInTheDocument();
  });

  it('escolhe o ícone pelo título e deixa o do admin quando não reconhece', () => {
    expect(iconeDoModulo('Bovinocultura & GMD')).toBe('boi');
    expect(iconeDoModulo('LCDPR & Fisco')).toBe('documento');
    expect(iconeDoModulo('Apicultura')).toBeNull();
  });

  it('só aceita vídeo do YouTube ou do Vimeo', () => {
    expect(urlVideoSegura('https://youtu.be/abc123XYZ')).toBe(
      'https://www.youtube.com/embed/abc123XYZ'
    );
    expect(urlVideoSegura('https://vimeo.com/123456')).toBe(
      'https://player.vimeo.com/video/123456'
    );
    expect(urlVideoSegura('https://exemplo.com/video.mp4')).toBeNull();
    expect(urlVideoSegura(null)).toBeNull();
  });
});
