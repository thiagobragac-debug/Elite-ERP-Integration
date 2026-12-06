import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest';
import * as Sentry from '@sentry/react';
import {
  initSentry,
  setUserContext,
  setTenantContext,
  setModuleContext,
  clearSentryContext,
  loadSentry,
} from './sentry';

// Mock Sentry module
vi.mock('@sentry/react', () => ({
  init: vi.fn(),
  setUser: vi.fn(),
  setTag: vi.fn(),
  setContext: vi.fn(),
  browserTracingIntegration: vi.fn(() => 'browserTracingIntegration'),
  replayIntegration: vi.fn(() => 'replayIntegration'),
  reactRouterV6BrowserTracingIntegration: vi.fn(() => 'reactRouterIntegration'),
}));

describe('Sentry Configuration', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    // Reset environment variables
    import.meta.env.VITE_SENTRY_DSN = undefined;
    import.meta.env.MODE = 'test';
    import.meta.env.PROD = false;
  });

  describe('initSentry', () => {
    it('should not initialize when DSN is not configured', async () => {
      const consoleWarnSpy = vi.spyOn(console, 'warn').mockImplementation(() => {});

      initSentry();

      await loadSentry(); // o SDK é carregado sob demanda: espera o init terminar

      expect(Sentry.init).not.toHaveBeenCalled();
      consoleWarnSpy.mockRestore();
    });

    it('should not initialize in development mode', async () => {
      import.meta.env.VITE_SENTRY_DSN = 'https://test@sentry.io/123';
      import.meta.env.PROD = false;
      const consoleLogSpy = vi.spyOn(console, 'log').mockImplementation(() => {});

      initSentry();

      await loadSentry(); // o SDK é carregado sob demanda: espera o init terminar

      expect(Sentry.init).not.toHaveBeenCalled();
      expect(consoleLogSpy).toHaveBeenCalledWith(
        expect.stringContaining('Skipping initialization in development')
      );
      consoleLogSpy.mockRestore();
    });

    it('should initialize in production with correct configuration', async () => {
      import.meta.env.VITE_SENTRY_DSN = 'https://test@sentry.io/123';
      import.meta.env.PROD = true;
      import.meta.env.MODE = 'production';
      const consoleLogSpy = vi.spyOn(console, 'log').mockImplementation(() => {});

      initSentry();

      await loadSentry(); // o SDK é carregado sob demanda: espera o init terminar

      expect(Sentry.init).toHaveBeenCalledWith(
        expect.objectContaining({
          dsn: 'https://test@sentry.io/123',
          environment: 'production',
          tracesSampleRate: 0.1,
          replaysSessionSampleRate: 0.1,
          replaysOnErrorSampleRate: 1.0,
        })
      );
      consoleLogSpy.mockRestore();
    });

    it('should warn in production when DSN is not configured', async () => {
      import.meta.env.VITE_SENTRY_DSN = ''; // atribuir undefined viraria a string 'undefined'
      import.meta.env.PROD = true;
      const consoleWarnSpy = vi.spyOn(console, 'warn').mockImplementation(() => {});

      initSentry();

      await loadSentry(); // o SDK é carregado sob demanda: espera o init terminar

      expect(Sentry.init).not.toHaveBeenCalled();
      expect(consoleWarnSpy).toHaveBeenCalledWith(expect.stringContaining('DSN not configured'));
      consoleWarnSpy.mockRestore();
    });
  });

  describe('setUserContext', () => {
    beforeEach(async () => {
      // Os setters só falam com o SDK quando o Sentry está habilitado (produção + DSN)
      import.meta.env.VITE_SENTRY_DSN = 'https://test@sentry.io/123';
      import.meta.env.PROD = true;
      const logSpy = vi.spyOn(console, 'log').mockImplementation(() => {});
      initSentry();
      await loadSentry();
      logSpy.mockRestore();
      vi.clearAllMocks();
    });

    it('should set user context with all required fields', async () => {
      const user = {
        id: 'user123',
        email: 'test@example.com',
        role: 'admin',
      };
      const tenantId = 'tenant456';

      setUserContext(user, tenantId);
      await loadSentry(); // as chamadas ao SDK são enfileiradas na promise de carga

      expect(Sentry.setUser).toHaveBeenCalledWith({
        id: 'user123',
        email: 'test@example.com',
        role: 'admin',
        tenant_id: 'tenant456',
      });
    });

    it('should set user context without tenant_id when null', async () => {
      const user = {
        id: 'user123',
        email: 'test@example.com',
        role: 'admin',
      };

      setUserContext(user, null);
      await loadSentry(); // as chamadas ao SDK são enfileiradas na promise de carga

      expect(Sentry.setUser).toHaveBeenCalledWith({
        id: 'user123',
        email: 'test@example.com',
        role: 'admin',
        tenant_id: undefined,
      });
    });

    it('should clear user context when user is null', async () => {
      setUserContext(null, null);
      await loadSentry(); // as chamadas ao SDK são enfileiradas na promise de carga

      expect(Sentry.setUser).toHaveBeenCalledWith(null);
    });
  });

  describe('setTenantContext', () => {
    beforeEach(async () => {
      // Os setters só falam com o SDK quando o Sentry está habilitado (produção + DSN)
      import.meta.env.VITE_SENTRY_DSN = 'https://test@sentry.io/123';
      import.meta.env.PROD = true;
      const logSpy = vi.spyOn(console, 'log').mockImplementation(() => {});
      initSentry();
      await loadSentry();
      logSpy.mockRestore();
      vi.clearAllMocks();
    });

    it('should set tenant context with id and name', async () => {
      setTenantContext('tenant123', 'Acme Corp');
      await loadSentry(); // as chamadas ao SDK são enfileiradas na promise de carga

      expect(Sentry.setTag).toHaveBeenCalledWith('tenant_id', 'tenant123');
      expect(Sentry.setContext).toHaveBeenCalledWith('tenant', {
        id: 'tenant123',
        name: 'Acme Corp',
      });
    });

    it('should set tenant context with id only', async () => {
      setTenantContext('tenant123');
      await loadSentry(); // as chamadas ao SDK são enfileiradas na promise de carga

      expect(Sentry.setTag).toHaveBeenCalledWith('tenant_id', 'tenant123');
      expect(Sentry.setContext).toHaveBeenCalledWith('tenant', {
        id: 'tenant123',
        name: 'Unknown',
      });
    });

    it('should clear tenant context when tenantId is null', async () => {
      setTenantContext(null);
      await loadSentry(); // as chamadas ao SDK são enfileiradas na promise de carga

      expect(Sentry.setTag).toHaveBeenCalledWith('tenant_id', 'none');
      expect(Sentry.setContext).toHaveBeenCalledWith('tenant', null);
    });
  });

  describe('setModuleContext', () => {
    beforeEach(async () => {
      // Os setters só falam com o SDK quando o Sentry está habilitado (produção + DSN)
      import.meta.env.VITE_SENTRY_DSN = 'https://test@sentry.io/123';
      import.meta.env.PROD = true;
      const logSpy = vi.spyOn(console, 'log').mockImplementation(() => {});
      initSentry();
      await loadSentry();
      logSpy.mockRestore();
      vi.clearAllMocks();
    });

    it('should set module and page context', async () => {
      setModuleContext('Bovinocultura', 'AnimalManagement');
      await loadSentry(); // as chamadas ao SDK são enfileiradas na promise de carga

      expect(Sentry.setTag).toHaveBeenCalledWith('module', 'Bovinocultura');
      expect(Sentry.setTag).toHaveBeenCalledWith('page', 'AnimalManagement');
      expect(Sentry.setContext).toHaveBeenCalledWith('navigation', {
        module: 'Bovinocultura',
        page: 'AnimalManagement',
      });
    });

    it('should set module context without page', async () => {
      setModuleContext('Financeiro');
      await loadSentry(); // as chamadas ao SDK são enfileiradas na promise de carga

      expect(Sentry.setTag).toHaveBeenCalledWith('module', 'Financeiro');
      expect(Sentry.setTag).not.toHaveBeenCalledWith('page', expect.anything());
    });
  });

  describe('clearSentryContext', () => {
    beforeEach(async () => {
      // Os setters só falam com o SDK quando o Sentry está habilitado (produção + DSN)
      import.meta.env.VITE_SENTRY_DSN = 'https://test@sentry.io/123';
      import.meta.env.PROD = true;
      const logSpy = vi.spyOn(console, 'log').mockImplementation(() => {});
      initSentry();
      await loadSentry();
      logSpy.mockRestore();
      vi.clearAllMocks();
    });

    it('should clear all Sentry contexts', async () => {
      clearSentryContext();
      await loadSentry(); // as chamadas ao SDK são enfileiradas na promise de carga

      expect(Sentry.setUser).toHaveBeenCalledWith(null);
      expect(Sentry.setTag).toHaveBeenCalledWith('tenant_id', 'none');
      expect(Sentry.setTag).toHaveBeenCalledWith('module', 'none');
      expect(Sentry.setTag).toHaveBeenCalledWith('page', 'none');
      expect(Sentry.setContext).toHaveBeenCalledWith('tenant', null);
      expect(Sentry.setContext).toHaveBeenCalledWith('navigation', null);
    });
  });

  describe('Sensitive Data Filtering', () => {
    it('should filter password fields from event data', async () => {
      import.meta.env.VITE_SENTRY_DSN = 'https://test@sentry.io/123';
      import.meta.env.PROD = true;
      const consoleLogSpy = vi.spyOn(console, 'log').mockImplementation(() => {});

      initSentry();

      await loadSentry(); // o SDK é carregado sob demanda: espera o init terminar

      const initCall = (Sentry.init as any).mock.calls[0][0];
      const { beforeSend } = initCall;

      const event = {
        request: {
          data: {
            username: 'testuser',
            password: 'secret123',
            email: 'test@example.com',
          },
        },
      };

      const filtered = beforeSend(event, {});

      expect(filtered.request.data.password).toBe('[FILTERED]');
      expect(filtered.request.data.username).toBe('testuser');
      expect(filtered.request.data.email).toBe('test@example.com');

      consoleLogSpy.mockRestore();
    });

    it('should filter token fields from event data', async () => {
      import.meta.env.VITE_SENTRY_DSN = 'https://test@sentry.io/123';
      import.meta.env.PROD = true;
      const consoleLogSpy = vi.spyOn(console, 'log').mockImplementation(() => {});

      initSentry();

      await loadSentry(); // o SDK é carregado sob demanda: espera o init terminar

      const initCall = (Sentry.init as any).mock.calls[0][0];
      const { beforeSend } = initCall;

      const event = {
        request: {
          data: {
            user_id: '123',
            access_token: 'abc123',
            api_key: 'secret_key',
          },
        },
      };

      const filtered = beforeSend(event, {});

      expect(filtered.request.data.access_token).toBe('[FILTERED]');
      expect(filtered.request.data.api_key).toBe('[FILTERED]');
      expect(filtered.request.data.user_id).toBe('123');

      consoleLogSpy.mockRestore();
    });

    it('should filter sensitive headers', async () => {
      import.meta.env.VITE_SENTRY_DSN = 'https://test@sentry.io/123';
      import.meta.env.PROD = true;
      const consoleLogSpy = vi.spyOn(console, 'log').mockImplementation(() => {});

      initSentry();

      await loadSentry(); // o SDK é carregado sob demanda: espera o init terminar

      const initCall = (Sentry.init as any).mock.calls[0][0];
      const { beforeSend } = initCall;

      const event = {
        request: {
          headers: {
            'Content-Type': 'application/json',
            Authorization: 'Bearer secret_token',
            Cookie: 'session=abc123',
          },
        },
      };

      const filtered = beforeSend(event, {});

      expect(filtered.request.headers.Authorization).toBeUndefined();
      expect(filtered.request.headers.Cookie).toBeUndefined();
      expect(filtered.request.headers['Content-Type']).toBe('application/json');

      consoleLogSpy.mockRestore();
    });

    it('should filter nested sensitive data', async () => {
      import.meta.env.VITE_SENTRY_DSN = 'https://test@sentry.io/123';
      import.meta.env.PROD = true;
      const consoleLogSpy = vi.spyOn(console, 'log').mockImplementation(() => {});

      initSentry();

      await loadSentry(); // o SDK é carregado sob demanda: espera o init terminar

      const initCall = (Sentry.init as any).mock.calls[0][0];
      const { beforeSend } = initCall;

      const event = {
        extra: {
          user: {
            name: 'John Doe',
            credentials: {
              password: 'secret',
              api_key: 'key123',
            },
          },
        },
      };

      const filtered = beforeSend(event, {});

      expect(filtered.extra.user.name).toBe('John Doe');
      expect(filtered.extra.user.credentials.password).toBe('[FILTERED]');
      expect(filtered.extra.user.credentials.api_key).toBe('[FILTERED]');

      consoleLogSpy.mockRestore();
    });

    it('should filter sensitive data from breadcrumbs', async () => {
      import.meta.env.VITE_SENTRY_DSN = 'https://test@sentry.io/123';
      import.meta.env.PROD = true;
      const consoleLogSpy = vi.spyOn(console, 'log').mockImplementation(() => {});

      initSentry();

      await loadSentry(); // o SDK é carregado sob demanda: espera o init terminar

      const initCall = (Sentry.init as any).mock.calls[0][0];
      const { beforeSend } = initCall;

      const event = {
        breadcrumbs: [
          {
            message: 'User login',
            data: {
              username: 'testuser',
              password: 'secret',
            },
          },
        ],
      };

      const filtered = beforeSend(event, {});

      expect(filtered.breadcrumbs[0].data.username).toBe('testuser');
      expect(filtered.breadcrumbs[0].data.password).toBe('[FILTERED]');

      consoleLogSpy.mockRestore();
    });

    it('should add error_type tags based on error message', async () => {
      import.meta.env.VITE_SENTRY_DSN = 'https://test@sentry.io/123';
      import.meta.env.PROD = true;
      const consoleLogSpy = vi.spyOn(console, 'log').mockImplementation(() => {});

      initSentry();

      await loadSentry(); // o SDK é carregado sob demanda: espera o init terminar

      const initCall = (Sentry.init as any).mock.calls[0][0];
      const { beforeSend } = initCall;

      const networkError = new Error('fetch failed: network error');
      const event = { tags: {} };

      const filtered = beforeSend(event, { originalException: networkError });

      expect(filtered.tags.error_type).toBe('network');

      consoleLogSpy.mockRestore();
    });

    it('should tag authentication errors', async () => {
      import.meta.env.VITE_SENTRY_DSN = 'https://test@sentry.io/123';
      import.meta.env.PROD = true;
      const consoleLogSpy = vi.spyOn(console, 'log').mockImplementation(() => {});

      initSentry();

      await loadSentry(); // o SDK é carregado sob demanda: espera o init terminar

      const initCall = (Sentry.init as any).mock.calls[0][0];
      const { beforeSend } = initCall;

      const authError = new Error('unauthorized access');
      const event = { tags: {} };

      const filtered = beforeSend(event, { originalException: authError });

      expect(filtered.tags.error_type).toBe('authentication');

      consoleLogSpy.mockRestore();
    });
  });
});
