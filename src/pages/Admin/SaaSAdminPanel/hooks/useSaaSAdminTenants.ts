import { useState } from 'react';
import { textoDoUso } from '../../../../utils/limitesPorCriacao';
import { supabase } from '../../../../lib/supabase';
import { convidarAdminDaDemo } from '../../../../lib/suporteAcesso';
import { logAudit } from '../../../../utils/audit';
import toast from 'react-hot-toast';
import { lerAcessoSuporte, limparAcessoSuporte } from '../../../../utils/suporteAcesso';
import { normalizarStatusCliente } from '../../../../utils/tenantStatus';

export const useSaaSAdminTenants = (
  user: any,
  isSaving: boolean,
  setIsSaving: (v: boolean) => void,
  setAuditLogsList: React.Dispatch<React.SetStateAction<any[]>>
) => {
  const [tenantsList, setTenantsList] = useState<any[]>([]);
  const [tenantsLoading, setTenantsLoading] = useState(true);

  const [isTenantModalOpen, setIsTenantModalOpen] = useState(false);
  const [selectedTenant, setSelectedTenant] = useState<any>(null);

  const [isCreateDemoModalOpen, setIsCreateDemoModalOpen] = useState(false);
  const [isDeleteDemoModalOpen, setIsDeleteDemoModalOpen] = useState(false);
  const [demoTenantName, setDemoTenantName] = useState('');
  const [tenantToDelete, setTenantToDelete] = useState<any>(null);
  const [deleteConfirmationInput, setDeleteConfirmationInput] = useState('');
  const [isDeleting, setIsDeleting] = useState(false);

  const [isAuditLogModalOpen, setIsAuditLogModalOpen] = useState(false);
  const [selectedAuditTenant, setSelectedAuditTenant] = useState<any>(null);
  const [auditLogs, setAuditLogs] = useState<any[]>([]);
  const [logsLoading, setLogsLoading] = useState(false);

  const fetchTenants = async () => {
    try {
      setTenantsLoading(true);
      const { data, error }: any = await supabase
        .from('tenants')
        .select('*', { count: 'exact' })
        .order('created_at', { ascending: true });

      if (error) {
        throw error;
      }

      // Usuários e animais reais por organização (as colunas ficavam sempre em 0)
      const { data: usoData } = await supabase.rpc('saas_tenants_uso');
      interface UsoDoCliente {
        tenant_id: string;
        usuarios: number;
        animais: number;
        criacoes?: Record<string, number>;
      }
      const uso = new Map(((usoData as UsoDoCliente[]) || []).map((u) => [u.tenant_id, u]));

      const mappedData = (data || []).map((t: any) => ({
        ...t,
        // vazio = o uso não foi lido; zero seria mentira
        uso_animais: uso.has(t.id)
          ? textoDoUso(uso.get(t.id)?.animais ?? 0, uso.get(t.id)?.criacoes)
          : '',
        animals: uso.get(t.id)?.animais ?? 0,
        name: t.name || t.nome || 'Tenant Sem Nome',
        plan: t.plan || t.plano || 'Starter',
        users: uso.get(t.id)?.usuarios ?? (Number(t.users) || 0),
        storage: t.storage || '0 GB',
        status: normalizarStatusCliente(t.status),
      }));
      setTenantsList(mappedData);
    } catch (err) {
      console.error('Erro ao buscar Tenants:', err);
      setTenantsList([]);
    } finally {
      setTenantsLoading(false);
    }
  };

  const fetchAuditLogs = async (tenantId: string) => {
    try {
      setLogsLoading(true);
      // PCT-03d: resumo da auditoria do cliente pela RPC do super admin (sem old_data/new_data/description).
      const { data, error } = await supabase.rpc('fn_saas_auditoria_global', {
        p_limite: 50,
        p_tenant_id: tenantId,
      });

      if (error) {
        throw error;
      }

      const mappedLogs = (data || []).map((log: any) => ({
        id: log.id,
        action: log.action || 'AÇÃO',
        entity: log.entity || 'Tenant',
        entity_id: tenantId,
        created_at: log.created_at,
        description: `Entidade: ${log.entity || ''}`,
      }));

      setAuditLogs(mappedLogs);
    } catch (err) {
      console.error('Error fetching audit logs:', err);
      setAuditLogs([]);
    } finally {
      setLogsLoading(false);
    }
  };

  const openAuditLogs = (tenant: any) => {
    setSelectedAuditTenant(tenant);
    setIsAuditLogModalOpen(true);
    fetchAuditLogs(tenant.id);
  };

  const handleSaveTenant = async (data: any) => {
    try {
      const tenantData: any = {
        status: data.status,
        email: data.email,
        nome: data.name,
        plano: data.plan,
        settings: data.settings,
      };

      // Atualiza gateway_ids apenas se algum Customer ID foi informado manualmente
      if (data.stripeCustomerId || data.asaasCustomerId || data.pagarmeCustomerId) {
        const { data: currentTenant } = await supabase
          .from('tenants')
          .select('gateway_ids')
          .eq('id', selectedTenant?.id || '')
          .single();
        const existingIds = currentTenant?.gateway_ids || {};
        tenantData.gateway_ids = {
          ...existingIds,
          ...(data.stripeCustomerId
            ? { stripe: { ...existingIds.stripe, customerId: data.stripeCustomerId } }
            : {}),
          ...(data.asaasCustomerId
            ? { asaas: { ...existingIds.asaas, customerId: data.asaasCustomerId } }
            : {}),
          ...(data.pagarmeCustomerId
            ? { pagarme: { ...existingIds.pagarme, customerId: data.pagarmeCustomerId } }
            : {}),
        };
      }

      if (selectedTenant) {
        const { error } = await supabase
          .from('tenants')
          .update(tenantData)
          .eq('id', selectedTenant.id);
        if (error) {
          throw error;
        }
      } else {
        const { data: newTenant, error } = await supabase
          .from('tenants')
          .insert([{ ...tenantData, is_template: true }])
          .select()
          .single();
        if (error) {
          throw error;
        }

        if (newTenant) {
          const defaultProfiles = [
            {
              tenant_id: newTenant.id,
              nome: 'Administrador',
              descricao: 'Acesso total e irrestrito ao sistema.',
              permissoes: ['all'],
            },
            {
              tenant_id: newTenant.id,
              nome: 'Gerente de Rebanho',
              descricao: 'Gestão completa do rebanho, nutrição, sanidade e pesagens.',
              permissoes: [
                'bovinocultura',
                'bovinocultura_dashboard',
                'bovinocultura_animais',
                'bovinocultura_saude',
              ],
            },
            {
              tenant_id: newTenant.id,
              nome: 'Analista Financeiro',
              descricao: 'Acesso às operações de contas a pagar, receber e fluxo de caixa.',
              permissoes: [
                'financeiro',
                'financeiro_dashboard',
                'financeiro_operacoes',
                'financeiro_bancos',
              ],
            },
            {
              tenant_id: newTenant.id,
              nome: 'Comprador',
              descricao: 'Gestão de cotações, fornecedores e pedidos de compra.',
              permissoes: ['compras', 'compras_pedidos', 'compras_fornecedores'],
            },
            {
              tenant_id: newTenant.id,
              nome: 'Gestor de Frota',
              descricao: 'Controle de abastecimentos e manutenções de máquinas.',
              permissoes: ['frota', 'frota_abastecimento', 'frota_manutencao'],
            },
            {
              tenant_id: newTenant.id,
              nome: 'Encarregado de Estoque',
              descricao: 'Controle de movimentações e armazéns.',
              permissoes: ['logistica', 'logistica_armazens'],
            },
          ];

          const { error: profileError } = await supabase
            .from('perfis_usuario')
            .insert(defaultProfiles);
          if (profileError) {
            console.error('Erro ao criar perfis padrão:', profileError);
          }

          await supabase.from('categorias_sistema').delete().eq('tenant_id', newTenant.id);
          await supabase.from('perfis_usuario').delete().eq('tenant_id', newTenant.id);

          const { error: cloneError } = await supabase.rpc('clone_tenant_from_template', {
            p_new_tenant_id: newTenant.id,
            p_nome: newTenant.nome || data.name,
            p_documento: newTenant.documento || data.cnpj,
            p_is_demo: false,
          });

          if (cloneError) {
            console.error('Erro ao clonar dados do template master:', cloneError);
          } else {
            await supabase.from('tenants').update({ is_template: false }).eq('id', newTenant.id);
          }
        }
      }

      await fetchTenants();
      toast.success(
        `Parceiro "${data.name}" ${selectedTenant ? 'atualizado' : 'cadastrado'} com sucesso!`
      );
      setIsTenantModalOpen(false);
      logAudit({
        tenant_id: '00000000-0000-0000-0000-000000000000',
        user_id: user?.id,
        action: selectedTenant ? 'Update Tenant' : 'Create Tenant',
        entity: 'Tenants',
        new_data: {
          details: `Tenant ${data.name} ${selectedTenant ? 'updated' : 'created'}`,
          status: 'success',
        },
      });

      const newAuditLog = {
        id: `audit-${Date.now()}`,
        action: selectedTenant ? 'TENANT_UPDATE' : 'TENANT_CREATE',
        tenant: data.name,
        admin: user?.email || 'Administrador',
        time: 'Agora mesmo',
        status: 'success',
        details: `Parceiro "${data.name}" ${selectedTenant ? 'atualizado' : 'cadastrado'} no ecossistema.`,
      };
      setAuditLogsList((prev) => [newAuditLog, ...prev]);
    } catch (err) {
      console.error('Error saving tenant:', err);
      toast.error('Erro ao salvar parceiro.');
    }
  };

  const handleToggleTenant = async (tenant: any, active: boolean) => {
    const newStatus = active ? 'ativo' : 'suspenso';
    const anterior = normalizarStatusCliente(tenant.status);
    setTenantsList((prev) =>
      prev.map((t) => (t.id === tenant.id ? { ...t, status: newStatus } : t))
    );
    try {
      // SAAS-06: o status tem efeito no servidor (fn_pode_modulo recusa escrita); a função grava a trilha.
      const { error: statusError } = await supabase.rpc('fn_saas_definir_status_tenant', {
        p_tenant: tenant.id,
        p_status: newStatus,
        p_motivo: 'manual',
      });
      if (statusError) {
        throw statusError;
      }
      toast.success(active ? 'Cliente reativado.' : 'Cliente suspenso.');
    } catch (err: any) {
      setTenantsList((prev) =>
        prev.map((t) => (t.id === tenant.id ? { ...t, status: anterior } : t))
      );
      console.error('[ToggleTenant] Error:', err);
      toast.error(err?.message || 'Erro ao atualizar status.');
    }
  };

  const handleCreateDemoTenant = async (config: {
    name: string;
    trialDuration: number;
    seedData: boolean;
    modules: string[];
    email?: string;
  }) => {
    if (!config.name.trim()) {
      toast.error('Por favor, informe o nome do tenant.');
      return;
    }
    setIsSaving(true);
    try {
      const { data: newTenant, error } = await supabase
        .from('tenants')
        .insert([
          {
            nome: config.name.trim(),
            email: 'demo@sistema.internal',
            plano: 'Plano Prenhez (Trial 14 Dias)',
            status: 'ativo',
            is_demo: true,
            trial_ends_at: new Date(
              Date.now() + Math.max(1, Number(config.trialDuration) || 14) * 86400000
            ).toISOString(),
            is_template: true,
            settings: {
              trialDuration: config.trialDuration,
              seedData: config.seedData,
              modules: config.modules,
            },
          },
        ])
        .select()
        .single();

      if (error) {
        throw error;
      }

      if (newTenant) {
        await supabase.from('categorias_sistema').delete().eq('tenant_id', newTenant.id);
        await supabase.from('perfis_usuario').delete().eq('tenant_id', newTenant.id);

        const { error: cloneError } = await supabase.rpc('clone_tenant_from_template', {
          p_new_tenant_id: newTenant.id,
          p_nome: newTenant.nome,
          p_documento: null,
          p_is_demo: true,
        });

        if (cloneError) {
          console.error('Erro ao clonar dados para a Demo:', cloneError);
          toast.error(`Erro ao criar base/clonar: ${cloneError.message}`);
        } else {
          await supabase.from('tenants').update({ is_template: false }).eq('id', newTenant.id);
          // Dados de exemplo de verdade (fazendas, lotes, animais, pesagens, contas): só para demo
          if (config.seedData) {
            const { error: seedError } = await supabase.rpc('seed_demo_tenant', {
              p_tenant: newTenant.id,
            });
            if (seedError) {
              toast.error(
                'A demonstração foi criada, mas os dados de exemplo falharam. Tente de novo.'
              );
            }
          }
        }
      }

      // Convite do interessado: a demonstração já existe, então uma falha aqui só avisa.
      const emailInteressado = (config.email || '').trim();
      if (newTenant && emailInteressado) {
        const convite = await convidarAdminDaDemo(newTenant.id, emailInteressado, config.name);
        if (convite.ok) {
          toast.success(`Convite enviado para ${emailInteressado}.`);
        } else {
          toast.error(
            `A demonstração foi criada, mas o convite não foi enviado: ${convite.mensagem}`
          );
        }
      }

      logAudit({
        tenant_id: '00000000-0000-0000-0000-000000000000',
        user_id: undefined,
        direto: true,
        action: 'Create Demo Tenant',
        entity: 'Tenants',
        new_data: { details: `Demo Tenant ${config.name.trim()} created`, status: 'success' },
      });

      await fetchTenants();
      setIsCreateDemoModalOpen(false);
      setDemoTenantName('');
      toast.success(
        'Base de demonstração criada com sucesso! Cargos e permissões foram herdados do Template Master.'
      );
    } catch (err: any) {
      console.error('Erro ao criar Demo Tenant:', err);
      toast.error(`Falha ao criar base demo: ${err.message || err}`);
    } finally {
      setIsSaving(false);
    }
  };

  const handleDeleteDemoTenant = async () => {
    if (!tenantToDelete) {
      return;
    }
    if (deleteConfirmationInput !== tenantToDelete.name) {
      toast.error('O nome digitado não confere.');
      return;
    }
    setIsDeleting(true);
    try {
      const { error } = await supabase.rpc('delete_demo_tenant', {
        target_tenant_id: tenantToDelete.id,
      });

      if (error) {
        throw error;
      }

      if (lerAcessoSuporte()?.tenantId === tenantToDelete.id) {
        limparAcessoSuporte();
      }

      logAudit({
        tenant_id: '00000000-0000-0000-0000-000000000000',
        user_id: undefined,
        action: 'Delete Demo Tenant',
        entity: 'Tenants',
        new_data: { details: `Demo Tenant ${tenantToDelete.name} deleted`, status: 'success' },
      });

      await fetchTenants();
      setIsDeleteDemoModalOpen(false);
      setTenantToDelete(null);
      setDeleteConfirmationInput('');
      toast.success('Base de demonstração excluída com sucesso de forma limpa do ecossistema.');
    } catch (err: any) {
      console.error('Erro ao deletar Demo Tenant:', err);
      toast.error(`Erro de segurança ao excluir base demo: ${err.message || err}`);
    } finally {
      setIsDeleting(false);
    }
  };

  return {
    tenantsList,
    setTenantsList,
    tenantsLoading,
    fetchTenants,
    isTenantModalOpen,
    setIsTenantModalOpen,
    selectedTenant,
    setSelectedTenant,
    handleSaveTenant,
    handleToggleTenant,
    isCreateDemoModalOpen,
    setIsCreateDemoModalOpen,
    isDeleteDemoModalOpen,
    setIsDeleteDemoModalOpen,
    demoTenantName,
    setDemoTenantName,
    tenantToDelete,
    setTenantToDelete,
    deleteConfirmationInput,
    setDeleteConfirmationInput,
    isDeleting,
    setIsDeleting,
    handleCreateDemoTenant,
    handleDeleteDemoTenant,
    fetchAuditLogs,
    isAuditLogModalOpen,
    setIsAuditLogModalOpen,
    selectedAuditTenant,
    setSelectedAuditTenant,
    auditLogs,
    setAuditLogs,
    logsLoading,
    openAuditLogs,
  };
};
