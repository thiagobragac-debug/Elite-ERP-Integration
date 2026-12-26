import React from 'react';
import { Navigate } from 'react-router-dom';
import { useAuth } from '../../contexts/AuthContext';
import { useTenantCore } from '../../contexts/TenantContext';
import { usePermissions } from '../../hooks/usePermissions';
import { UpgradeRequired } from '../Feedback/UpgradeRequired';
import { planoTemModulo } from '../../utils/planModules';
import { planoSemRestricao } from '../../utils/menuAcesso';
import { harasContratado, MODULO_HARAS } from '../../utils/haras';

interface PermissionGuardProps {
  children: React.ReactNode;
  permission: string;
  /** Basta uma destas (lidas em leitura): ex. tela que serve a mais de uma área da Administração. */
  anyOf?: string[];
  fallback?: React.ReactNode;
}

export const PermissionGuard: React.FC<PermissionGuardProps> = ({
  children,
  permission,
  anyOf,
  fallback,
}) => {
  const { isAuthenticated } = useAuth();
  const { loading, tenant } = useTenantCore();
  const { can } = usePermissions();

  if (!isAuthenticated) {
    return <Navigate to="/login" replace />;
  }

  if (loading) {
    return (
      <div
        style={{
          display: 'flex',
          justifyContent: 'center',
          alignItems: 'center',
          height: '100vh',
          flexDirection: 'column',
          gap: 16,
        }}
      >
        <div
          style={{
            width: 40,
            height: 40,
            border: '3px solid var(--border)',
            borderTopColor: 'var(--brand)',
            borderRadius: '50%',
            animation: 'spin 1s linear infinite',
          }}
        />
        <span style={{ color: 'var(--text-muted)', fontSize: 13, fontWeight: 600 }}>
          Verificando permissões...
        </span>
        <style>{`@keyframes spin { 100% { transform: rotate(360deg); } }`}</style>
      </div>
    );
  }

  // A "permission" props usually came as module_name (e.g., 'financeiro')
  // We can treat it as module, action='read'
  // Or handle specific legacy permissions mapping like 'bovinocultura_animais' -> module='bovinocultura', action='read'
  const moduleName = permission.split('_')[0]; // ex: 'bovinocultura_animais' -> 'bovinocultura'

  // Converte nome de permissão legado para o formato da Sidebar/SaasModules para validação no plano
  const planModuleMapping: Record<string, string> = {
    admin: 'Administração',
    compras: 'Compra & Cotação',
    estoque: 'Estoque',
    logistica: 'Estoque',
    financeiro: 'Financeiro & Banco',
    frota: 'Máquina & Frota',
    mercado: 'Mercado',
    bovinocultura: 'Bovinocultura',
    comercial: 'Venda & CRM',
    vendas: 'Venda & CRM',
    haras: MODULO_HARAS,
  };

  const planSubmoduleMapping: Record<string, string> = {
    bovinocultura_dashboard: 'Bovinocultura:Intelligence Hub',
    bovinocultura_animais: 'Bovinocultura:Animais',
    bovinocultura_saude: 'Bovinocultura:Sanidade',
    // Chaves por tela: mantêm a mesma exigência de plano que as telas tinham antes da permissão por tela.
    bovinocultura_lotes: 'Bovinocultura:Animais',
    bovinocultura_pastos: 'Bovinocultura:Animais',
    bovinocultura_pesagem: 'Bovinocultura:Animais',
    bovinocultura_confinamento: 'Bovinocultura:Animais',
    bovinocultura_compras: 'Bovinocultura:Animais',
    bovinocultura_romaneios: 'Bovinocultura:Animais',
    bovinocultura_nutricao: 'Bovinocultura:Sanidade',
    bovinocultura_sanidade: 'Bovinocultura:Sanidade',
    bovinocultura_reproducao: 'Bovinocultura:Sanidade',
    frota_abastecimento: 'Máquina & Frota:Abastecimentos',
    frota_manutencao: 'Máquina & Frota:Manutenções',
    comercial_clientes: 'Venda & CRM:Clientes',
    comercial_pedidos: 'Venda & CRM:Pedidos de Venda',
    logistica_armazens: 'Estoque:Depósitos',
    compras_fornecedores: 'Compra & Cotação:Fornecedores',
    compras_pedidos: 'Compra & Cotação:Pedidos de Compra',
    financeiro_dashboard: 'Financeiro & Banco:Intelligence Hub',
    financeiro_bancos: 'Financeiro & Banco:Contas Bancárias',
    financeiro_operacoes: 'Financeiro & Banco:Contas a Pagar',
  };

  const mappedMainModule = planModuleMapping[moduleName] || moduleName;
  const mappedSubModule = planSubmoduleMapping[permission];

  // Chave completa da tela primeiro (ex.: bovinocultura_pesagem); sem chave específica no perfil,
  // can() cai na chave geral do módulo — o mesmo critério que o servidor usa (fn_pode_modulo).
  const hasRolePermission = anyOf ? anyOf.some((p) => can(p, 'read')) : can(permission, 'read');

  // Checks if the Tenant's Plan has access to this module
  let hasPlanPermission = true;
  const planModules = tenant?.plan_details?.modules;

  if (tenant && !planoSemRestricao(tenant) && Array.isArray(planModules)) {
    if (mappedSubModule) {
      hasPlanPermission = planoTemModulo(planModules, mappedSubModule);
    } else {
      hasPlanPermission = planoTemModulo(planModules, mappedMainModule);
    }
  }

  // pago à parte: plano sem restrição de módulos também precisa contratar
  if (mappedMainModule === MODULO_HARAS) {
    hasPlanPermission = harasContratado(tenant);
  }

  if (!hasRolePermission || !hasPlanPermission) {
    if (fallback) {
      return <>{fallback}</>;
    }

    if (!hasPlanPermission) {
      return <UpgradeRequired moduleName={mappedMainModule} isRoleRestriction={false} />;
    }

    if (!hasRolePermission) {
      return <UpgradeRequired moduleName={mappedMainModule} isRoleRestriction={true} />;
    }
  }

  return <>{children}</>;
};
