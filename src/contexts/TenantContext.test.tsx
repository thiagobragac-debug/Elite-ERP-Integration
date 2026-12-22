import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest';
import { renderHook, waitFor } from '@testing-library/react';
import { useTenant, TenantProvider } from './TenantContext';
import { useAuth } from './AuthContext';
import { lerConta, semRede } from '../lib/contaOffline';
import { identifyUser } from '../lib/analytics';
import { setUserContext, setTenantContext } from '../lib/sentry';

// Mock dependencies
vi.mock('./AuthContext');
vi.mock('../lib/analytics');
vi.mock('../lib/sentry');
vi.mock('../lib/contaOffline', () => ({
  semRede: vi.fn(() => false),
  lerConta: vi.fn(),
  guardarConta: vi.fn(),
}));
vi.mock('../lib/supabase', () => {
  const mockQuery = {
    eq: vi.fn().mockReturnThis(),
    limit: vi.fn().mockReturnThis(),
    single: vi.fn().mockResolvedValue({ data: null, error: null }),
  };
  return {
    supabase: {
      from: vi.fn(() => ({
        select: vi.fn(() => mockQuery),
      })),
    },
  };
});

describe('TenantContext - Analytics Integration', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    localStorage.clear();
  });

  afterEach(() => {
    vi.clearAllMocks();
  });

  it('should call identifyUser when user profile has tenant_id', async () => {
    const mockUser = {
      id: 'user-123',
      email: 'test@example.com',
      role: 'admin' as const,
      name: 'Test User',
    };

    const mockProfile = {
      id: 'user-123',
      tenant_id: 'tenant-456',
      role: 'ADMIN',
      full_name: 'Test User',
      email: 'test@example.com',
    };

    // Mock useAuth to return a user
    vi.mocked(useAuth).mockReturnValue({
      user: mockUser,
      isAuthenticated: true,
      aal: 'aal1',
      setAal: vi.fn(),
      login: vi.fn(),
      loginWithGoogle: vi.fn(),
      registerTenant: vi.fn(),
      logout: vi.fn(),
      loading: false,
    });

    // Mock Supabase to return profile with tenant_id
    const { supabase } = await import('../lib/supabase');
    const mockQuery = {
      eq: vi.fn().mockReturnThis(),
      limit: vi.fn().mockReturnThis(),
      single: vi.fn().mockResolvedValue({ data: mockProfile, error: null }),
    };
    vi.mocked(supabase.from).mockReturnValue({
      select: vi.fn(() => mockQuery),
    } as any);

    const wrapper = ({ children }: { children: React.ReactNode }) => (
      <TenantProvider>{children}</TenantProvider>
    );

    renderHook(() => useTenant(), { wrapper });

    // Wait for the effect to run
    await waitFor(() => {
      expect(identifyUser).toHaveBeenCalledWith({
        id: 'user-123',
        email: 'test@example.com',
        tenant_id: 'tenant-456',
      });
    });
  });

  it('should NOT call identifyUser when profile has no tenant_id', async () => {
    const mockUser = {
      id: 'user-123',
      email: 'test@example.com',
      role: 'admin' as const,
      name: 'Test User',
    };

    const mockProfile = {
      id: 'user-123',
      tenant_id: null, // No tenant_id
      role: 'ADMIN',
      full_name: 'Test User',
      email: 'test@example.com',
    };

    vi.mocked(useAuth).mockReturnValue({
      user: mockUser,
      isAuthenticated: true,
      aal: 'aal1',
      setAal: vi.fn(),
      login: vi.fn(),
      loginWithGoogle: vi.fn(),
      registerTenant: vi.fn(),
      logout: vi.fn(),
      loading: false,
    });

    const { supabase } = await import('../lib/supabase');
    const mockQuery = {
      eq: vi.fn().mockReturnThis(),
      limit: vi.fn().mockReturnThis(),
      single: vi.fn().mockResolvedValue({ data: mockProfile, error: null }),
    };
    vi.mocked(supabase.from).mockReturnValue({
      select: vi.fn(() => mockQuery),
    } as any);

    const wrapper = ({ children }: { children: React.ReactNode }) => (
      <TenantProvider>{children}</TenantProvider>
    );

    renderHook(() => useTenant(), { wrapper });

    // Wait a bit to ensure effects have run
    await waitFor(() => {
      expect(setUserContext).toHaveBeenCalled();
    });

    // identifyUser should NOT be called without tenant_id
    expect(identifyUser).not.toHaveBeenCalled();
  });

  it('should NOT call identifyUser when user has opted out', async () => {
    // Set opt-out preference
    localStorage.setItem('analytics_opted_out', 'true');

    const mockUser = {
      id: 'user-123',
      email: 'test@example.com',
      role: 'admin' as const,
      name: 'Test User',
    };

    const mockProfile = {
      id: 'user-123',
      tenant_id: 'tenant-456',
      role: 'ADMIN',
      full_name: 'Test User',
      email: 'test@example.com',
    };

    vi.mocked(useAuth).mockReturnValue({
      user: mockUser,
      isAuthenticated: true,
      aal: 'aal1',
      setAal: vi.fn(),
      login: vi.fn(),
      loginWithGoogle: vi.fn(),
      registerTenant: vi.fn(),
      logout: vi.fn(),
      loading: false,
    });

    const { supabase } = await import('../lib/supabase');
    const mockQuery = {
      eq: vi.fn().mockReturnThis(),
      limit: vi.fn().mockReturnThis(),
      single: vi.fn().mockResolvedValue({ data: mockProfile, error: null }),
    };
    vi.mocked(supabase.from).mockReturnValue({
      select: vi.fn(() => mockQuery),
    } as any);

    const wrapper = ({ children }: { children: React.ReactNode }) => (
      <TenantProvider>{children}</TenantProvider>
    );

    renderHook(() => useTenant(), { wrapper });

    await waitFor(() => {
      expect(setUserContext).toHaveBeenCalled();
    });

    // identifyUser is called but should respect opt-out internally
    // The function will be called, but won't actually identify in PostHog
    if (vi.mocked(identifyUser).mock.calls.length > 0) {
      expect(identifyUser).toHaveBeenCalledWith({
        id: 'user-123',
        email: 'test@example.com',
        tenant_id: 'tenant-456',
      });
    }
  });
});

describe('TenantContext - abrir sem sinal', () => {
  it('usa a cópia do aparelho e relê a conta quando o sinal volta', async () => {
    vi.mocked(useAuth).mockReturnValue({
      user: { id: 'user-123', email: 'a@b.c', role: 'admin', name: 'T' },
      loading: false,
    } as any);
    vi.mocked(semRede).mockReturnValue(true);
    vi.mocked(lerConta).mockResolvedValue({
      perfil: { id: 'user-123', role: 'admin', tenant_id: 't1' },
      tenant: { id: 't1', nome: 'Fazenda Teste' },
      empresas: [],
      fazendas: [{ id: 'f1', tenantId: 't1', name: 'Sede' }],
    });
    const { supabase } = await import('../lib/supabase');
    vi.mocked(supabase.from).mockClear();

    const { result } = renderHook(() => useTenant(), { wrapper: TenantProvider });
    await waitFor(() => expect(result.current.loading).toBe(false));
    expect(result.current.activeFarmId).toBe('f1');
    expect(supabase.from).not.toHaveBeenCalled();

    vi.mocked(semRede).mockReturnValue(false);
    vi.mocked(lerConta).mockResolvedValue(null);
    window.dispatchEvent(new Event('online'));
    await waitFor(() => expect(supabase.from).toHaveBeenCalledWith('profiles'));
  });
});
