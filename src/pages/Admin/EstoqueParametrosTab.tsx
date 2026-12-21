import React, { useState } from 'react';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { usePermissions } from '../../hooks/usePermissions';

/** Parâmetros do estoque que antes só mudavam por SQL (EST-19). */
export const EstoqueParametrosTab: React.FC = () => {
  const { activeTenantId } = useTenant();
  const { can } = usePermissions();
  const queryClient = useQueryClient();
  const podeEditar = can('admin_config', 'write');
  const [edit, setEdit] = useState<{
    negativo?: boolean;
    vencido?: boolean;
    limite?: string;
    dias?: string;
    retro?: string;
    perda?: string;
    recebimento?: boolean;
    tolQtd?: string;
    tolPreco?: string;
  }>({});
  const [salvando, setSalvando] = useState(false);

  const { data: settings } = useQuery({
    queryKey: ['estoque_parametros', activeTenantId],
    queryFn: async () => {
      const { data, error } = await supabase
        .from('tenants')
        .select('settings')
        .eq('id', activeTenantId)
        .maybeSingle();
      if (error) {
        throw error;
      }
      return (data?.settings || {}) as Record<string, any>;
    },
    enabled: !!activeTenantId,
  });

  const negativo = edit.negativo ?? settings?.allow_negative_stock === true;
  const vencido = edit.vencido ?? settings?.permitir_consumo_vencido === true;
  const limite = edit.limite ?? String(Number(settings?.inventario_aprovacao_acima_de || 0));
  const dias = edit.dias ?? String(Number(settings?.dias_alerta_vencimento || 30));
  const retro = edit.retro ?? String(Number(settings?.estoque_dias_retroativos ?? 5));
  const perda = edit.perda ?? String(Number(settings?.perda_aprovacao_acima_de || 0));
  const recebimento = edit.recebimento ?? settings?.transferencia_com_recebimento !== false;
  const tolQtd = edit.tolQtd ?? String(Number(settings?.compras_tolerancia_qtd_pct ?? 5));
  const tolPreco = edit.tolPreco ?? String(Number(settings?.compras_tolerancia_preco_pct ?? 0));
  const setDias = (v: string) => setEdit((e) => ({ ...e, dias: v }));
  const setNegativo = (v: boolean) => setEdit((e) => ({ ...e, negativo: v }));
  const setVencido = (v: boolean) => setEdit((e) => ({ ...e, vencido: v }));
  const setLimite = (v: string) => setEdit((e) => ({ ...e, limite: v }));

  const salvar = async () => {
    const valor = Number(limite.replace(',', '.'));
    if (!(valor >= 0)) {
      toast.error('O limite de aprovação deve ser um valor em reais, zero ou maior.');
      return;
    }
    const diasN = Number(dias);
    if (!Number.isInteger(diasN) || diasN < 1 || diasN > 365) {
      toast.error('Os dias de alerta de vencimento devem ser um número inteiro de 1 a 365.');
      return;
    }
    const retroN = Number(retro);
    if (!Number.isInteger(retroN) || retroN < 0 || retroN > 365) {
      toast.error('Os dias de lançamento retroativo devem ser um número inteiro de 0 a 365.');
      return;
    }
    const perdaN = Number(perda.replace(',', '.'));
    if (!(perdaN >= 0)) {
      toast.error('O limite de aprovação de perdas deve ser um valor em reais, zero ou maior.');
      return;
    }
    const tolQtdN = Number(tolQtd.replace(',', '.'));
    const tolPrecoN = Number(tolPreco.replace(',', '.'));
    if (!(tolQtdN >= 0 && tolQtdN <= 100) || !(tolPrecoN >= 0 && tolPrecoN <= 100)) {
      toast.error('As tolerâncias de recebimento devem ser porcentagens de 0 a 100.');
      return;
    }
    setSalvando(true);
    const { error } = await supabase.rpc('atualizar_parametros_estoque', {
      p_settings: {
        allow_negative_stock: negativo,
        permitir_consumo_vencido: vencido,
        inventario_aprovacao_acima_de: valor,
        dias_alerta_vencimento: diasN,
        estoque_dias_retroativos: retroN,
        perda_aprovacao_acima_de: perdaN,
        transferencia_com_recebimento: recebimento,
        compras_tolerancia_qtd_pct: tolQtdN,
        compras_tolerancia_preco_pct: tolPrecoN,
      },
    });
    setSalvando(false);
    if (error) {
      toast.error(error.message);
      return;
    }
    toast.success('Parâmetros do estoque salvos.');
    setEdit({});
    queryClient.invalidateQueries({ queryKey: ['estoque_parametros'] });
  };

  const linha: React.CSSProperties = { display: 'flex', gap: 10, alignItems: 'flex-start' };
  return (
    <div
      className="hub-content"
      style={{ display: 'flex', flexDirection: 'column', gap: 18, maxWidth: 720 }}
    >
      <label style={linha}>
        <input
          type="checkbox"
          checked={negativo}
          disabled={!podeEditar}
          onChange={(e) => setNegativo(e.target.checked)}
        />
        <span>
          <strong>Permitir saldo negativo</strong>
          <br />
          <small>Desligado (recomendado): a saída acima do saldo é barrada.</small>
        </span>
      </label>
      <label style={linha}>
        <input
          type="checkbox"
          checked={vencido}
          disabled={!podeEditar}
          onChange={(e) => setVencido(e.target.checked)}
        />
        <span>
          <strong>Permitir consumo de lote vencido</strong>
          <br />
          <small>Desligado (recomendado): lote vencido só sai com o motivo "Vencimento".</small>
        </span>
      </label>
      <label style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
        <strong>Inventário: aprovar só acima de (R$)</strong>
        <input
          className="tauze-input"
          style={{ maxWidth: 200 }}
          type="number"
          min="0"
          step="0.01"
          value={limite}
          disabled={!podeEditar}
          onChange={(e) => setLimite(e.target.value)}
        />
        <small>
          Zero: todo inventário com diferença espera a aprovação de outra pessoa. Acima de zero:
          perdas + sobras até esse valor concluem sem aprovação.
        </small>
      </label>
      <label style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
        <strong>Alerta de vencimento (dias)</strong>
        <input
          className="tauze-input"
          style={{ maxWidth: 200 }}
          type="number"
          min="1"
          max="365"
          step="1"
          value={dias}
          disabled={!podeEditar}
          onChange={(e) => setDias(e.target.value)}
        />
        <small>Lotes que vencem dentro desse prazo entram no alerta do painel (padrão 30).</small>
      </label>
      <label style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
        <strong>Entrada retroativa sem aprovador (dias)</strong>
        <input
          className="tauze-input"
          style={{ maxWidth: 200 }}
          type="number"
          min="0"
          max="365"
          step="1"
          value={retro}
          disabled={!podeEditar}
          onChange={(e) => setEdit((x) => ({ ...x, retro: e.target.value }))}
        />
        <small>
          Entrada manual com data mais antiga que isso só é lançada por quem aprova o estoque
          (padrão 5). Notas fiscais, estornos e inventário não entram nesta regra.
        </small>
      </label>
      <label style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
        <strong>Perdas, ajustes e doações: aprovar acima de (R$)</strong>
        <input
          className="tauze-input"
          style={{ maxWidth: 200 }}
          type="number"
          min="0"
          step="0.01"
          value={perda}
          disabled={!podeEditar}
          onChange={(e) => setEdit((x) => ({ ...x, perda: e.target.value }))}
        />
        <small>
          Zero: perdas, vencimentos, ajustes e doações não exigem aprovação. Acima de zero: saída
          desses tipos com valor maior exige quem aprova o estoque.
        </small>
      </label>
      <label style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
        <strong>Conferência da nota: tolerância de quantidade (%)</strong>
        <input
          className="tauze-input"
          style={{ maxWidth: 200 }}
          type="number"
          min="0"
          max="100"
          step="0.1"
          value={tolQtd}
          disabled={!podeEditar}
          onChange={(e) => setEdit((x) => ({ ...x, tolQtd: e.target.value }))}
        />
        <small>
          Diferença aceita entre o recebido e o pedido sem pedir aprovação (padrão 5). Para ração a
          granel, 1 a 2% costuma ser razoável.
        </small>
      </label>
      <label style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
        <strong>Conferência da nota: tolerância de preço (%)</strong>
        <input
          className="tauze-input"
          style={{ maxWidth: 200 }}
          type="number"
          min="0"
          max="100"
          step="0.1"
          value={tolPreco}
          disabled={!podeEditar}
          onChange={(e) => setEdit((x) => ({ ...x, tolPreco: e.target.value }))}
        />
        <small>
          Diferença aceita entre o preço da nota e o do pedido (padrão 0: qualquer diferença é
          apontada).
        </small>
      </label>
      <label style={linha}>
        <input
          type="checkbox"
          checked={recebimento}
          disabled={!podeEditar}
          onChange={(e) => setEdit((x) => ({ ...x, recebimento: e.target.checked }))}
        />
        <span>
          <strong>Transferência entre fazendas com recebimento</strong>
          <br />
          <small>
            Ligado (recomendado): a carga fica em trânsito até a fazenda de destino confirmar o que
            chegou.
          </small>
        </span>
      </label>
      {podeEditar && (
        <button
          className="btn-primary"
          style={{ alignSelf: 'flex-start' }}
          disabled={salvando}
          onClick={salvar}
        >
          {salvando ? 'Salvando...' : 'Salvar parâmetros'}
        </button>
      )}
    </div>
  );
};
