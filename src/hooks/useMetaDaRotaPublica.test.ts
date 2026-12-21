import { describe, it, expect } from 'vitest';
import { tituloDaRotaPublica } from './useMetaDaRotaPublica';

describe('tituloDaRotaPublica', () => {
  it('dá título próprio a cada página pública', () => {
    expect(tituloDaRotaPublica('/login')).toMatch(/Entrar/);
    expect(tituloDaRotaPublica('/cadastro/')).toMatch(/Criar conta/);
    expect(tituloDaRotaPublica('/')).toMatch(/Tauze ERP/);
  });
  it('não mexe em rota privada', () => {
    expect(tituloDaRotaPublica('/financeiro/contas')).toBeNull();
  });
});
