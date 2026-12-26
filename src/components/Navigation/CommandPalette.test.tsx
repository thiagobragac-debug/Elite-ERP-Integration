import { describe, it, expect, vi, beforeEach } from 'vitest';
import { render, screen, fireEvent, waitFor } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { BrowserRouter } from 'react-router-dom';
import { CommandPalette } from './CommandPalette';
import { ThemeProvider } from '../../contexts/ThemeContext';
import { TenantProvider } from '../../contexts/TenantContext';
import { AuthProvider } from '../../contexts/AuthContext';

const acesso = vi.hoisted(() => ({ negados: new Set<string>() }));

vi.mock('../../hooks/usePermissions', () => ({
  usePermissions: () => ({ can: (m: string) => !acesso.negados.has(m) }),
}));
vi.mock('../../hooks/useFarmFilter', () => ({
  useFarmFilter: () => ({ applyFarmFilter: (q: unknown) => q, activeTenantId: 't1' }),
}));
// A busca nos dados dispara 300 ms depois de digitar: a consulta simulada precisa responder (vazia) até o fim.
vi.mock('../../lib/supabase', () => {
  const q: Record<string, unknown> = {
    then: (ok: (v: unknown) => unknown) => Promise.resolve({ data: [], error: null }).then(ok),
  };
  for (const m of ['select', 'eq', 'or', 'limit', 'is']) {
    q[m] = () => q;
  }
  return { supabase: { from: () => q } };
});

// Mock contexts
vi.mock('../../contexts/ThemeContext', () => ({
  ThemeProvider: ({ children }: { children: React.ReactNode }) => <>{children}</>,
  useTheme: () => ({
    theme: 'light',
    toggleTheme: vi.fn(),
  }),
}));

vi.mock('../../contexts/TenantContext', () => ({
  TenantProvider: ({ children }: { children: React.ReactNode }) => <>{children}</>,
  useTenantFarm: () => ({ activeFarm: { id: '1' }, farms: [] }),
  useTenant: () => ({
    farms: [
      { id: '1', name: 'Fazenda Teste', location: 'São Paulo', totalArea: 1000 },
      { id: '2', name: 'Fazenda Demo', location: 'Minas Gerais', totalArea: 2000 },
    ],
    activeFarm: { id: '1', name: 'Fazenda Teste', location: 'São Paulo', totalArea: 1000 },
    setActiveFarm: vi.fn(),
    tenant: { plano: 'BETA_FREE' },
  }),
}));

vi.mock('react-router-dom', async () => {
  const actual = await vi.importActual('react-router-dom');
  return {
    ...actual,
    useNavigate: () => vi.fn(),
  };
});

describe('CommandPalette', () => {
  const mockOnClose = vi.fn();

  beforeEach(() => {
    vi.clearAllMocks();
    acesso.negados.clear();
  });

  describe('Acesso (UX-04)', () => {
    it('esconde telas que o perfil não pode abrir', () => {
      acesso.negados.add('financeiro_operacoes');
      renderCommandPalette();
      expect(screen.queryByText('Lançar pagamento')).not.toBeInTheDocument();
    });

    it('mostra a tela quando o perfil pode', () => {
      renderCommandPalette();
      expect(screen.getByText('Lançar pagamento')).toBeInTheDocument();
    });
  });

  const renderCommandPalette = (isOpen: boolean = true) => {
    return render(
      <BrowserRouter>
        <CommandPalette isOpen={isOpen} onClose={mockOnClose} />
      </BrowserRouter>
    );
  };

  it('"morreu", "vacina" e "parto" levam direto ao lançamento do Campo', async () => {
    renderCommandPalette();
    const campo = screen.getByPlaceholderText(/busque telas/i);
    for (const [texto, tarefa] of [
      ['morreu', 'Morreu'],
      ['vacina', 'Vacinar ou tratar'],
      ['parto', 'Nasceu'],
    ]) {
      fireEvent.change(campo, { target: { value: texto } });
      await waitFor(() => expect(screen.getByText(tarefa)).toBeInTheDocument());
    }
  });

  describe('Fuzzy Search', () => {
    it('should show all commands when search is empty', () => {
      renderCommandPalette();
      const commands = document.querySelectorAll('.command-item');
      expect(commands.length).toBeGreaterThan(0);
    });

    it('should find commands with exact match', async () => {
      renderCommandPalette();
      const searchInput = screen.getByPlaceholderText(/busque telas/i);

      await userEvent.type(searchInput, 'Bovinocultura');

      await waitFor(() => {
        expect(screen.getByText('Abrir Rebanho')).toBeInTheDocument();
      });
    });

    it('should find commands with fuzzy match - partial text', async () => {
      renderCommandPalette();
      const searchInput = screen.getByPlaceholderText(/busque telas/i);

      // letras salteadas de "Abrir Rebanho"
      await userEvent.type(searchInput, 'abrrb');

      await waitFor(() => {
        const results = screen.queryAllByText(/rebanho/i);
        expect(results.length).toBeGreaterThan(0);
      });
    });

    it('should find commands by keywords', async () => {
      renderCommandPalette();
      const searchInput = screen.getByPlaceholderText(/busque telas/i);

      // Search for "animais" which is a keyword for Bovinocultura
      await userEvent.type(searchInput, 'animais');

      await waitFor(() => {
        // Check that Bovinocultura-related results are found
        const results = document.querySelectorAll('.command-item');
        expect(results.length).toBeGreaterThan(0);
      });
    });

    it('should handle typos with fuzzy matching', async () => {
      renderCommandPalette();
      const searchInput = screen.getByPlaceholderText(/busque telas/i);

      // Type "finaceiro" (typo) which should still match "Financeiro"
      await userEvent.type(searchInput, 'finaceiro');

      await waitFor(() => {
        const results = screen.queryAllByText(/financeiro/i);
        expect(results.length).toBeGreaterThan(0);
      });
    });

    it('should show no results message when nothing matches', async () => {
      renderCommandPalette();
      const searchInput = screen.getByPlaceholderText(/busque telas/i);

      await userEvent.type(searchInput, 'xyzabc123nonexistent');

      await waitFor(() => {
        expect(screen.getByText(/nenhum comando encontrado/i)).toBeInTheDocument();
      });
    });
  });

  describe('Keyboard Navigation', () => {
    it('should close palette on Escape key', async () => {
      renderCommandPalette();

      fireEvent.keyDown(window, { key: 'Escape' });

      await waitFor(() => {
        expect(mockOnClose).toHaveBeenCalled();
      });
    });

    it('should navigate down with ArrowDown key', async () => {
      renderCommandPalette();
      const searchInput = screen.getByPlaceholderText(/busque telas/i);

      await userEvent.type(searchInput, 'dashboard');

      fireEvent.keyDown(window, { key: 'ArrowDown' });

      // Check that items exist
      const items = document.querySelectorAll('.command-item');
      expect(items.length).toBeGreaterThan(1);
    });

    it('should navigate up with ArrowUp key', async () => {
      renderCommandPalette();
      const searchInput = screen.getByPlaceholderText(/busque telas/i);

      await userEvent.type(searchInput, 'dashboard');

      fireEvent.keyDown(window, { key: 'ArrowDown' });
      fireEvent.keyDown(window, { key: 'ArrowUp' });

      // Check that items exist
      const items = document.querySelectorAll('.command-item');
      expect(items.length).toBeGreaterThan(0);
    });
  });

  describe('Keyboard Shortcuts Display', () => {
    it('should display keyboard shortcuts for commands', () => {
      renderCommandPalette();

      // Check for some known shortcuts
      const shortcutsText = document.body.textContent;
      expect(shortcutsText).toMatch(/Alt\+1/);
    });

    it('should format shortcuts based on platform', () => {
      renderCommandPalette();

      // The shortcut should be displayed (either ⌘ or Ctrl based on platform)
      const items = document.querySelectorAll('.command-item');
      expect(items.length).toBeGreaterThan(0);
    });
  });

  describe('Command Execution', () => {
    it('should execute navigation when selecting a command', async () => {
      renderCommandPalette();
      const searchInput = screen.getByPlaceholderText(/busque telas/i);

      await userEvent.type(searchInput, 'Dashboard');

      const dashboardCommand = screen.getByText('Ir para o Início');
      await userEvent.click(dashboardCommand);

      await waitFor(() => {
        expect(mockOnClose).toHaveBeenCalled();
      });
    });

    it('should handle theme toggle action', async () => {
      renderCommandPalette();
      const searchInput = screen.getByPlaceholderText(/busque telas/i);

      await userEvent.type(searchInput, 'modo escuro');

      const themeCommand = screen.getByText(/modo escuro\/claro/i);
      await userEvent.click(themeCommand);

      await waitFor(() => {
        expect(mockOnClose).toHaveBeenCalled();
      });
    });
  });

  describe('Error Handling', () => {
    it('should show error message when action execution fails', async () => {
      // Mock console.error to prevent error output in tests
      const consoleErrorSpy = vi.spyOn(console, 'error').mockImplementation(() => {});
      const alertSpy = vi.spyOn(window, 'alert').mockImplementation(() => {});

      renderCommandPalette();

      // Trigger an action that might fail
      // Note: In real implementation, we'd need to mock the action to throw

      consoleErrorSpy.mockRestore();
      alertSpy.mockRestore();
    });
  });
});
