import React from 'react';
import { useAuth } from '../../contexts/AuthContext';
import { useTenantProfile } from '../../contexts/TenantContext';
import { useCampoNoAparelho } from '../../hooks/useCampoNoAparelho';
import { useMediaQuery } from '../../hooks/useMediaQuery';
import { confirmarSaida } from '../../lib/sairDaConta';
import { APARELHO_DE_MAO, guardarEntrada } from '../../lib/entradaDoAparelho';

/**
 * Pé do início do Campo. No computador, liga o Campo de tela cheia (balança, curral, cantina); com o Campo
 * ocupando a tela, diz quem está lançando e deixa trocar de pessoa, porque o aparelho pode ser de todos.
 */
export const EsteAparelho: React.FC = () => {
  const { logout } = useAuth();
  const { userProfile } = useTenantProfile();
  const { soCampo } = useCampoNoAparelho();
  const deMao = useMediaQuery(APARELHO_DE_MAO);

  if (!soCampo) {
    return deMao ? null : (
      <button type="button" className="campo-link" onClick={() => guardarEntrada('campo')}>
        Usar só o Campo neste computador
      </button>
    );
  }
  return (
    <div className="campo-linha">
      <div>
        {userProfile?.full_name || 'Sua conta'}
        <small>Tudo o que for lançado aqui sai neste nome.</small>
      </div>
      <button
        type="button"
        className="campo-link"
        onClick={() => void confirmarSaida().then((sair) => sair && void logout())}
      >
        Trocar de pessoa
      </button>
    </div>
  );
};
