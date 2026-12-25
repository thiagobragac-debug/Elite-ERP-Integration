import { lerTudo } from '../../utils/supabasePaging';
import { notaDoRomaneio, ROTULO_NOTA_ROMANEIO } from '../../lib/notaDoRomaneio';
import { decimal } from '../../utils/format';
import React, { useState, useEffect, useRef } from 'react';
import { useFormDraft } from '../../hooks/useFormDraft';

import ReactDOM from 'react-dom';
import toast from 'react-hot-toast';
import {
  FileText,
  User,
  Calendar,
  DollarSign,
  Package,
  Truck,
  Building2,
  FileDigit,
  ArrowUpRight,
  Hash,
  Layers,
  Settings,
  CreditCard,
  Banknote,
  Scale,
  AlertCircle,
} from 'lucide-react';
import { SidePanel } from '../Layout/SidePanel';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { InsumoEntryTable, type InsumoItem } from './InsumoEntryTable';
import { useConfigFiscal } from '../../hooks/useConfigFiscal';
import { chaveAcessoValida, formatarChave, somenteDigitos } from '../../lib/chaveAcesso';
import { SearchableSelect } from './SearchableSelect';
import { DateInput } from '../../components/Form/DateInput';
import { hojeBrasilia } from '../../utils/date';
import { CampoNumero, CampoMoeda } from '../Form/CampoNumero';

const todayLocalISO = () => hojeBrasilia();

interface OutputInvoiceFormProps {
  isOpen: boolean;
  onClose: () => void;
  onSubmit: (data: any) => unknown;
  initialData?: any;
  actionId?: number;
  /** Pedido a faturar (botão "Faturar" em Pedidos): preenche cliente, contrato e itens. */
  pedidoId?: string | null;
}

export const OutputInvoiceForm: React.FC<OutputInvoiceFormProps> = ({
  isOpen,
  onClose,
  onSubmit,
  initialData,
  actionId,
  pedidoId,
}) => {
  const { activeFarm, companies, activeCompany, activeTenantId } = useTenant();
  const { formData, setFormData, clearDraft } = useFormDraft({
    key: `output_invoice_form_${activeTenantId}`,
    initialState: {
      company_id: activeCompany?.id || '',
      sales_order_id: '',
      contrato_id: '',
      romaneio_id: '',
      invoice_number: 'Automático',
      series: '1',
      modelo_fiscal: '55',
      client_id: '',
      date: todayLocalISO(),
      total_value: '0',
      nature_of_operation: 'Venda de Produção Própria',

      // Logística
      transport_company: '',
      freight_type: 'CIF',
      vehicle_plate: '',
      gross_weight: '',
      freight_value: '',
      transportadora_id: '',

      // Documento fiscal emitido fora do sistema (VEN-12) e Funrural retido pelo comprador (VEN-09)
      chave_acesso: '',
      cfop: '',
      data_autorizacao: '',
      funrural_retem: false,
      funrural_valor: '',

      // Financeiro
      payment_condition: 'vista',
      payment_method: 'Boleto',
      installments: 1,
      generate_financial: true,

      description: '',
      iss_retido: '0',
      irrf_retido: '0',
      csll_retido: '0',
      pis_retido: '0',
      cofins_retido: '0',
      inss_retido: '0',
    },
    isOpen,
    isEditMode: !!initialData,
    itensForaDoRascunho: true,
  });
  const [items, setItems] = useState<InsumoItem[]>(initialData?.itens || []);

  const [clients, setClients] = useState<any[]>([]);
  const [transportadoras, setTransportadoras] = useState<any[]>([]);
  const { config: cfgFiscalVenda } = useConfigFiscal();
  const [pedidosCliente, setPedidosCliente] = useState<any[]>([]);
  const [contratosCliente, setContratosCliente] = useState<any[]>([]);
  const [romaneios, setRomaneios] = useState<any[]>([]);
  const [installmentsList, setInstallmentsList] = useState<any[]>([]);
  const [loading, setLoading] = useState(false);
  const [showFinancialConfirm, setShowFinancialConfirm] = useState(false);
  const [pendingMatches, setPendingMatches] = useState(0);

  const fetchClients = async () => {
    const { data } = await lerTudo<any>(
      supabase
        .from('parceiros')
        .select('id, nome')
        .eq('tenant_id', activeFarm?.tenantId || '')
        .eq('is_customer', true)
        .order('nome')
        .order('id')
    );
    if (data) {
      setClients(data);
    }
    const { data: todos } = await lerTudo<any>(
      supabase
        .from('parceiros')
        .select('id, nome')
        .eq('tenant_id', activeFarm?.tenantId || '')
        .order('nome')
        .order('id')
    );
    if (todos) {
      setTransportadoras(todos);
    }
  };

  useEffect(() => {
    if (isOpen && activeFarm) {
      queueMicrotask(() => {
        fetchClients();
      });
    }
  }, [isOpen, activeFarm]);

  useEffect(() => {
    if (!isOpen || !activeTenantId || !formData.client_id) {
      queueMicrotask(() => {
        setPedidosCliente([]);
        setContratosCliente([]);
      });
      return;
    }
    let cancelado = false;
    supabase
      .from('pedidos_venda')
      .select('id, numero_pedido, valor_total, status, data_pedido')
      .eq('tenant_id', activeTenantId)
      .eq('cliente_id', formData.client_id)
      .neq('status', 'canceled')
      .order('data_pedido', { ascending: false })
      .limit(50)
      .then(({ data }) => {
        if (!cancelado) {
          setPedidosCliente(data || []);
        }
      });
    supabase
      .from('contratos')
      .select('id, numero_contrato, produto_nome, quantidade, unidade, status, valor_total')
      .eq('tenant_id', activeTenantId)
      .eq('cliente_id', formData.client_id)
      .eq('status', 'active')
      .eq('aprovacao', 'APROVADO')
      .order('created_at', { ascending: false })
      .limit(50)
      .then(({ data }) => {
        if (!cancelado) {
          setContratosCliente(data || []);
        }
      });
    return () => {
      cancelado = true;
    };
  }, [isOpen, activeTenantId, formData.client_id]);

  // Barter: parte do contrato é paga em produtos, então o dinheiro a receber é menor que o valor do contrato.
  const [barterContrato, setBarterContrato] = useState<{ total: number; recebido: number } | null>(
    null
  );
  useEffect(() => {
    if (!isOpen || !activeTenantId || !formData.contrato_id) {
      queueMicrotask(() => setBarterContrato(null));
      return;
    }
    let ativo = true;
    supabase
      .from('contratos_barter')
      .select('quantidade, valor_unitario, status')
      .eq('tenant_id', activeTenantId)
      .eq('contrato_id', formData.contrato_id)
      .neq('status', 'CANCELADO')
      .then(({ data }) => {
        if (!ativo) {
          return;
        }
        const linhas = data || [];
        const valor = (b: any) => Number(b.quantidade || 0) * Number(b.valor_unitario || 0);
        setBarterContrato(
          linhas.length === 0
            ? null
            : {
                total: linhas.reduce((a, b) => a + valor(b), 0),
                recebido: linhas
                  .filter((b) => b.status === 'RECEBIDO')
                  .reduce((a, b) => a + valor(b), 0),
              }
        );
      });
    return () => {
      ativo = false;
    };
  }, [isOpen, activeTenantId, formData.contrato_id]);

  useEffect(() => {
    if (!isOpen || !activeTenantId) {
      return;
    }
    let cancelado = false;
    (async () => {
      const [rom, usados] = await Promise.all([
        supabase
          .from('romaneios')
          .select(
            'id, codigo, comprador, animais_qtd, status, tipo_destino, gta_numero, valor_estimado, valor_bruto, valor_bonificacoes, valor_funrural, valor_liquido, acerto_data'
          )
          .eq('tenant_id', activeTenantId)
          .in('tipo_destino', ['VENDA', 'ABATE'])
          .in('status', ['Pendente', 'Em Trânsito', 'Concluído'])
          .order('created_at', { ascending: false })
          .limit(200),
        supabase
          .from('notas_saida')
          .select('romaneio_id, valor_total, funrural_retido')
          .eq('tenant_id', activeTenantId)
          .neq('status', 'canceled')
          .not('romaneio_id', 'is', null),
      ]);
      if (cancelado) {
        return;
      }
      // ROM-05: a nota sai no embarque (valor estimado); depois do acerto, só o complemento que faltar
      setRomaneios(
        (rom.data || [])
          .map((r: any) => ({
            ...r,
            nota: notaDoRomaneio(
              r,
              (usados.data || []).filter((x: any) => x.romaneio_id === r.id)
            ),
          }))
          .filter((r: any) => r.nota.tipo !== 'NENHUMA')
      );
    })();
    return () => {
      cancelado = true;
    };
  }, [isOpen, activeTenantId]);

  const romaneioEscolhido = romaneios.find((r) => r.id === formData.romaneio_id) || null;

  // Escolher um romaneio: a nota é da venda de animais (valor do acerto), sem itens de estoque.
  const escolherRomaneio = (id: string) => {
    const r = romaneios.find((x) => x.id === id);
    setFormData((prev) => ({
      ...prev,
      romaneio_id: id,
      sales_order_id: id ? '' : prev.sales_order_id,
      nature_of_operation: id ? 'Venda de Animais (Romaneio)' : 'Venda de Produção Própria',
      generate_financial: !id,
      description: id && r ? `Romaneio ${r.codigo} - ${r.animais_qtd} cab.` : prev.description,
    }));
    if (id) {
      setItems([]);
    }
  };

  // Escolher um pedido traz os itens dele (o depósito de saída o usuário informa).
  const escolherPedido = async (idPedido: string) => {
    setFormData((prev) => ({ ...prev, sales_order_id: idPedido }));
    if (!idPedido) {
      return;
    }
    const { data: itens } = await supabase
      .from('pedidos_venda_itens')
      .select('produto_id, descricao, quantidade, unidade, preco_unitario, desconto')
      .eq('pedido_id', idPedido)
      .order('created_at');
    if (!itens || itens.length === 0) {
      toast('Este pedido não tem itens gravados; adicione os itens manualmente.');
      return;
    }
    // FIN-09: faturamento parcial: o que já saiu em notas não canceladas deste pedido é descontado.
    const { data: notasPed } = await supabase
      .from('notas_saida')
      .select('id')
      .eq('pedido_id', idPedido)
      .neq('status', 'canceled');
    const jaFaturado: Record<string, number> = {};
    const idsNotas = (notasPed || []).map((n: any) => n.id);
    if (idsNotas.length > 0) {
      const { data: itensNotas } = await supabase
        .from('notas_saida_itens')
        .select('produto_id, quantidade')
        .in('nota_id', idsNotas);
      (itensNotas || []).forEach((x: any) => {
        if (x.produto_id) {
          jaFaturado[x.produto_id] = (jaFaturado[x.produto_id] || 0) + Number(x.quantidade || 0);
        }
      });
    }
    const restantes = itens
      .map((i: any) => {
        const total = Number(i.quantidade) || 0;
        const restante = i.produto_id
          ? Math.max(0, total - (jaFaturado[i.produto_id] || 0))
          : total;
        if (i.produto_id) {
          jaFaturado[i.produto_id] = Math.max(0, (jaFaturado[i.produto_id] || 0) - total);
        }
        const fator = total > 0 ? restante / total : 0;
        return { ...i, quantidade: restante, desconto: (Number(i.desconto) || 0) * fator };
      })
      .filter((i: any) => i.quantidade > 0);
    if (restantes.length === 0) {
      toast('Este pedido já foi totalmente faturado.');
      return;
    }
    if (
      restantes.length < itens.length ||
      restantes.some((r: any, k: number) => r.quantidade !== Number(itens[k]?.quantidade))
    ) {
      toast('Faturamento parcial: as quantidades já refletem o que falta faturar neste pedido.');
    }
    const ids = restantes.map((i: any) => i.produto_id).filter(Boolean);
    const { data: prods } = await supabase
      .from('produtos')
      .select('id, tipo, is_storable, ncm')
      .in('id', ids);
    const info: Record<string, any> = {};
    (prods || []).forEach((p: any) => {
      info[p.id] = p;
    });
    setItems(
      restantes.map((i: any, n: number) => ({
        id: `ped-${idPedido}-${n}`,
        produto_id: i.produto_id || '',
        nome: i.descricao || '',
        quantidade: Number(i.quantidade) || 0,
        unidade: i.unidade || '',
        preco_unitario: Number(i.preco_unitario) || 0,
        despesa_adicional: 0,
        desconto: Number(i.desconto) || 0,
        deposito_id: '',
        total: Math.max(
          0,
          Number(i.quantidade) * Number(i.preco_unitario) - Number(i.desconto || 0)
        ),
        match_status: 'manual',
        tipo: info[i.produto_id]?.tipo,
        is_storable: info[i.produto_id]?.is_storable,
        xml_ncm: info[i.produto_id]?.ncm || undefined,
      })) as InsumoItem[]
    );
  };

  // "Faturar" em Pedidos: abre a nota já com cliente, contrato e itens do pedido.
  useEffect(() => {
    if (!isOpen || !pedidoId || !activeTenantId || !actionId) {
      return;
    }
    let cancelado = false;
    supabase
      .from('pedidos_venda')
      .select('id, cliente_id, contrato_id, status')
      .eq('tenant_id', activeTenantId)
      .eq('id', pedidoId)
      .maybeSingle()
      .then(({ data }) => {
        if (cancelado || !data) {
          return;
        }
        setFormData((prev) => ({
          ...prev,
          client_id: data.cliente_id || '',
          contrato_id: data.contrato_id || '',
          romaneio_id: '',
        }));
        void escolherPedido(pedidoId);
      });
    return () => {
      cancelado = true;
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [isOpen, pedidoId, activeTenantId, actionId]);

  // Reseta estados secundários ao fechar o painel
  useEffect(() => {
    if (!isOpen && !initialData) {
      queueMicrotask(() => {
        setItems([]);
        setInstallmentsList([]);
        setShowFinancialConfirm(false);
        setPendingMatches(0);
      });
    }
  }, [isOpen]);

  useEffect(() => {
    const total = items.reduce((acc, curr) => acc + (curr.total || 0), 0);
    setFormData((prev) => ({ ...prev, total_value: total.toString() }));
  }, [items]);

  const isServiceInvoice =
    formData.modelo_fiscal === '00' || items.some((item) => item.tipo === 'servico');

  const totalWithholdings =
    (parseFloat(formData.iss_retido) || 0) +
    (parseFloat(formData.irrf_retido) || 0) +
    (parseFloat(formData.csll_retido) || 0) +
    (parseFloat(formData.pis_retido) || 0) +
    (parseFloat(formData.cofins_retido) || 0) +
    (parseFloat(formData.inss_retido) || 0);

  const valorLiquido = Math.max(0, (parseFloat(formData.total_value) || 0) - totalWithholdings);
  // VEN-09: o comprador retém o Funrural da venda de produção; o valor é SUGESTÃO (percentual da Configuração fiscal) e editável.
  const funruralVenda = formData.funrural_retem ? parseFloat(formData.funrural_valor) || 0 : 0;
  const aliquotaFunruralVenda = cfgFiscalVenda?.funrural_aliquota_venda ?? null;
  const baseTitulos =
    (isServiceInvoice ? valorLiquido : parseFloat(formData.total_value) || 0) - funruralVenda;
  const chaveDigitada = somenteDigitos(formData.chave_acesso);
  const chaveStatus: 'vazia' | 'incompleta' | 'ok' | 'erro' =
    chaveDigitada.length === 0
      ? 'vazia'
      : chaveDigitada.length < 44
        ? 'incompleta'
        : chaveAcessoValida(chaveDigitada)
          ? 'ok'
          : 'erro';

  const dataDasParcelas = useRef('');
  const generateInstallments = () => {
    const count = formData.installments;
    const baseValue = baseTitulos;
    const valuePerInstallment = parseFloat((baseValue / count).toFixed(2));
    const newList: { id: number; dueDate: string; value: number }[] = [];

    const base = new Date(`${formData.date || todayLocalISO()}T12:00:00`);
    for (let i = 1; i <= count; i++) {
      const date = new Date(base);
      date.setDate(base.getDate() + 30 * i);
      const dueDate = `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, '0')}-${String(date.getDate()).padStart(2, '0')}`;
      newList.push({
        id: i,
        dueDate,
        value:
          i === count
            ? parseFloat((baseValue - valuePerInstallment * (count - 1)).toFixed(2))
            : valuePerInstallment,
      });
    }
    // Ajuste manual que ainda fecha com o valor a receber fica; mudou a data da nota, os vencimentos se refazem.
    const mesmaData = dataDasParcelas.current === formData.date;
    dataDasParcelas.current = formData.date;
    setInstallmentsList((prev) =>
      mesmaData &&
      prev.length === count &&
      prev.reduce((a, i) => a + (Number(i.value) || 0), 0).toFixed(2) === baseValue.toFixed(2)
        ? prev
        : newList
    );
  };

  // Handle installment generation
  useEffect(() => {
    if (
      formData.payment_condition === 'prazo' &&
      formData.total_value &&
      parseFloat(formData.total_value) > 0
    ) {
      queueMicrotask(generateInstallments);
    } else {
      queueMicrotask(() => setInstallmentsList([]));
    }
  }, [
    formData.payment_condition,
    formData.installments,
    formData.total_value,
    formData.date,
    baseTitulos, // já desconta as retenções de serviço e o Funrural
  ]);

  const updateInstallment = (id: number, field: string, value: any) => {
    setInstallmentsList((prev) =>
      prev.map((inst) => (inst.id === id ? { ...inst, [field]: value } : inst))
    );
  };

  const handleGenerateFinancialChange = (e: React.ChangeEvent<HTMLInputElement>) => {
    const isChecking = e.target.checked;
    if (!isChecking) {
      setShowFinancialConfirm(true);
    } else {
      setFormData((prev) => ({ ...prev, generate_financial: true }));
    }
  };

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!formData.client_id) {
      toast.error('Selecione o parceiro / destinatário da nota.');
      return;
    }
    if (!romaneioEscolhido) {
      if (items.length === 0) {
        toast.error('Adicione pelo menos um item à nota.');
        return;
      }
      const semProduto = items.findIndex((i) => !i.produto_id);
      if (semProduto >= 0) {
        toast.error(`Item ${semProduto + 1}: escolha o produto do catálogo.`);
        return;
      }
      const semQtd = items.findIndex((i) => !(Number(i.quantidade) > 0));
      if (semQtd >= 0) {
        toast.error(`Item ${semQtd + 1}: informe a quantidade.`);
        return;
      }
      if (!(parseFloat(formData.total_value) > 0)) {
        toast.error('O valor total da nota precisa ser maior que zero.');
        return;
      }
    } else if (!String(romaneioEscolhido.gta_numero || '').trim()) {
      toast.error(
        `O romaneio ${romaneioEscolhido.codigo} não tem GTA: informe o número no romaneio antes de emitir a nota.`
      );
      return;
    }
    if (chaveStatus === 'incompleta' || chaveStatus === 'erro') {
      toast.error(
        chaveStatus === 'erro'
          ? 'A chave de acesso não confere (dígito verificador). Confira os 44 dígitos.'
          : 'A chave de acesso precisa ter 44 dígitos (ou deixe em branco).'
      );
      return;
    }
    if (formData.cfop && !/^\d{4}$/.test(formData.cfop.trim())) {
      toast.error('O CFOP deve ter 4 dígitos.');
      return;
    }
    if (formData.generate_financial && formData.payment_condition === 'prazo') {
      const alvo = baseTitulos;
      const soma = installmentsList.reduce((acc, i) => acc + (Number(i.value) || 0), 0);
      if (installmentsList.length === 0 || soma.toFixed(2) !== alvo.toFixed(2)) {
        toast.error('A soma das parcelas precisa ser igual ao valor da nota.');
        return;
      }
    }
    setLoading(true);
    try {
      const ok = await onSubmit({
        ...formData,
        itens: items,
        installmentsList,
        iss_retido: isServiceInvoice ? parseFloat(formData.iss_retido) || 0 : 0,
        irrf_retido: isServiceInvoice ? parseFloat(formData.irrf_retido) || 0 : 0,
        csll_retido: isServiceInvoice ? parseFloat(formData.csll_retido) || 0 : 0,
        pis_retido: isServiceInvoice ? parseFloat(formData.pis_retido) || 0 : 0,
        cofins_retido: isServiceInvoice ? parseFloat(formData.cofins_retido) || 0 : 0,
        inss_retido: isServiceInvoice ? parseFloat(formData.inss_retido) || 0 : 0,
        valor_liquido: baseTitulos,
        funrural_retido: funruralVenda,
        chave_acesso: chaveDigitada || null,
      });
      if (ok === false) {
        return; // a gravação falhou: mantém o formulário aberto com o que foi digitado
      }
      clearDraft();
      onClose();
    } finally {
      setLoading(false);
    }
  };

  const financialConfirmOverlay = showFinancialConfirm
    ? ReactDOM.createPortal(
        <div
          role="dialog"
          aria-modal="true"
          aria-label="Confirmar financeiro da nota"
          style={{
            position: 'fixed',
            inset: 0,
            background: 'rgba(5, 8, 15, 0.75)',
            zIndex: 999999,
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
          }}
        >
          <div
            style={{
              background: 'hsl(var(--bg-card))',
              borderRadius: '16px',
              padding: '24px',
              maxWidth: '420px',
              width: '90%',
              boxShadow: '0 24px 80px rgba(0,0,0,0.5)',
              border: '1px solid hsl(var(--border))',
            }}
          >
            <div
              style={{ display: 'flex', alignItems: 'center', gap: '12px', marginBottom: '16px' }}
            >
              <div
                style={{
                  width: '40px',
                  height: '40px',
                  borderRadius: '10px',
                  background: 'hsl(var(--warning)/0.1)',
                  display: 'flex',
                  alignItems: 'center',
                  justifyContent: 'center',
                  color: 'hsl(var(--warning))',
                }}
              >
                <AlertCircle size={20} />
              </div>
              <div>
                <h3
                  style={{
                    margin: 0,
                    fontSize: '15px',
                    fontWeight: 800,
                    color: 'hsl(var(--text-main))',
                  }}
                >
                  Atenção
                </h3>
                <p style={{ margin: 0, fontSize: '12px', color: 'hsl(var(--text-muted))' }}>
                  Confirmação necessária
                </p>
              </div>
            </div>
            <p
              style={{
                margin: '0 0 24px 0',
                fontSize: '13px',
                color: 'hsl(var(--text-main))',
                lineHeight: 1.5,
              }}
            >
              Tem certeza que deseja registrar esta Nota SEM gerar os títulos financeiros? As
              obrigações no Contas a Receber não serão criadas automaticamente.
            </p>
            <div style={{ display: 'flex', gap: '12px', justifyContent: 'flex-end' }}>
              <button
                type="button"
                onClick={() => setShowFinancialConfirm(false)}
                style={{
                  padding: '10px 16px',
                  borderRadius: '10px',
                  border: '1px solid hsl(var(--border))',
                  background: 'hsl(var(--bg-main))',
                  color: 'hsl(var(--text-main))',
                  cursor: 'pointer',
                  fontWeight: 700,
                  fontSize: '13px',
                }}
              >
                Cancelar
              </button>
              <button
                type="button"
                onClick={() => {
                  setFormData((prev) => ({ ...prev, generate_financial: false }));
                  setShowFinancialConfirm(false);
                }}
                style={{
                  padding: '10px 16px',
                  borderRadius: '10px',
                  border: 'none',
                  background: 'hsl(var(--warning))',
                  color: 'hsl(var(--warning-foreground))',
                  cursor: 'pointer',
                  fontWeight: 700,
                  fontSize: '13px',
                }}
              >
                Sim, desativar
              </button>
            </div>
          </div>
        </div>,
        document.body
      )
    : null;

  return (
    <>
      {financialConfirmOverlay}
      <SidePanel
        isOpen={isOpen}
        onClose={() => {
          if (showFinancialConfirm) {
            setShowFinancialConfirm(false);
          } else {
            onClose();
          }
        }}
        onCancel={() => {
          clearDraft();
          setShowFinancialConfirm(false);
          onClose();
        }}
        onSubmit={handleSubmit}
        title="Registrar Nota Fiscal de Saída"
        subtitle="Registro interno da venda: baixa o estoque e gera o contas a receber. Não transmite à SEFAZ."
        icon={ArrowUpRight}
        loading={loading}
        submitLabel="Registrar Nota"
        submitDisabled={pendingMatches > 0}
        submitDisabledHint="Resolva os itens sem vínculo antes de salvar"
        size="xxlarge"
      >
        <section className="tauze-form-section">
          <div
            className="tauze-section-header"
            style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}
          >
            <div style={{ display: 'flex', alignItems: 'center', gap: '8px' }}>
              <div className="tauze-section-badge">PASSO 01</div>
              <h4 className="tauze-section-title">Identificação da Nota</h4>
            </div>
          </div>

          <div
            className="tauze-input-grid"
            style={{
              gridTemplateColumns: '1.2fr 1.2fr 0.8fr 1.2fr 1.2fr',
              gap: '16px',
              marginBottom: '16px',
            }}
          >
            <div className="tauze-field-group">
              <label className="tauze-label">
                <Building2 size={14} /> Empresa / Unidade Vendedora
              </label>
              <SearchableSelect
                value={formData.company_id}
                onChange={(val: any) => setFormData({ ...formData, company_id: val })}
                options={[
                  { value: '', label: 'Selecione a empresa...' },
                  ...(companies || []).map((c) => ({ value: String(c.id), label: String(c.name) })),
                ]}
              />
            </div>

            <div className="tauze-field-group">
              <label className="tauze-label">
                <Settings size={14} /> Natureza da Operação (CFOP)
              </label>
              <SearchableSelect
                value={formData.nature_of_operation}
                onChange={(val: any) => setFormData({ ...formData, nature_of_operation: val })}
                options={[
                  { value: 'Venda de Produção Própria', label: 'Venda de Produção Própria' },
                  {
                    value: 'Venda de Mercadoria Terceiros',
                    label: 'Venda de Mercadoria Terceiros',
                  },
                  {
                    value: 'Remessa para Industrialização',
                    label: 'Remessa para Industrialização',
                  },
                  { value: 'Venda de Animais (Romaneio)', label: 'Venda de Animais (Romaneio)' },
                  { value: 'Transferência entre Unidades', label: 'Transferência entre Unidades' },
                  { value: 'Devolução de Compra', label: 'Devolução de Compra' },
                ]}
              />
            </div>

            <div className="tauze-field-group">
              <label className="tauze-label">
                <Calendar size={14} /> Data de Emissão
              </label>
              <DateInput
                className="tauze-input"
                type="date"
                value={formData.date}
                onChange={(e) => setFormData({ ...formData, date: e.target.value })}
                required
              />
            </div>

            <div className="tauze-field-group">
              <label className="tauze-label">
                <User size={14} /> Parceiro / Destinatário
              </label>
              <SearchableSelect
                value={formData.client_id}
                onChange={(val: any) => setFormData({ ...formData, client_id: val })}
                options={[
                  { value: '', label: 'Selecione o parceiro...' },
                  ...(clients || []).map((c) => ({ value: String(c.id), label: String(c.nome) })),
                ]}
              />
            </div>

            <div className="tauze-field-group">
              <label className="tauze-label">
                <FileText size={14} /> Pedido de Venda (opcional)
              </label>
              <SearchableSelect
                value={formData.sales_order_id || ''}
                onChange={(val: any) => escolherPedido(val)}
                options={[
                  {
                    value: '',
                    label: formData.client_id
                      ? 'Sem vínculo (emissão avulsa)'
                      : 'Escolha o parceiro primeiro',
                  },
                  ...pedidosCliente.map((p) => ({
                    value: String(p.id),
                    label: `${p.numero_pedido} • ${Number(p.valor_total).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })} • ${p.status === 'delivered' ? 'entregue' : 'pendente'}`,
                  })),
                ]}
              />
              {barterContrato && (
                <small style={{ color: 'hsl(var(--text-muted))', display: 'block', marginTop: 6 }}>
                  Este contrato tem{' '}
                  {barterContrato.total.toLocaleString('pt-BR', {
                    style: 'currency',
                    currency: 'BRL',
                  })}{' '}
                  em barter (já recebido:{' '}
                  {barterContrato.recebido.toLocaleString('pt-BR', {
                    style: 'currency',
                    currency: 'BRL',
                  })}
                  ). Ajuste as parcelas para refletir só o que será pago em dinheiro.
                </small>
              )}
            </div>

            <div className="tauze-field-group">
              <label className="tauze-label">
                <FileText size={14} /> Contrato (opcional — abate o saldo a entregar)
              </label>
              <SearchableSelect
                value={formData.contrato_id || ''}
                onChange={(val: any) => setFormData({ ...formData, contrato_id: val })}
                options={[
                  {
                    value: '',
                    label: formData.client_id ? 'Sem contrato' : 'Escolha o parceiro primeiro',
                  },
                  ...contratosCliente.map((c) => ({
                    value: String(c.id),
                    label: `${c.numero_contrato || String(c.id).slice(0, 8).toUpperCase()} • ${c.produto_nome || 'contrato'}${c.quantidade ? ` • ${Number(c.quantidade).toLocaleString('pt-BR')} ${c.unidade || ''}` : ''}`,
                  })),
                ]}
              />
            </div>

            <div className="tauze-field-group">
              <label className="tauze-label">
                <FileText size={14} /> Romaneio de Venda de Animais (opcional)
              </label>
              <SearchableSelect
                value={formData.romaneio_id || ''}
                onChange={(val: any) => escolherRomaneio(val)}
                options={[
                  { value: '', label: 'Sem romaneio' },
                  ...romaneios.map((r) => ({
                    value: String(r.id),
                    label: `${r.codigo} • ${r.comprador} • ${r.animais_qtd} cab. • ${Number(r.nota.valor).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })} (${ROTULO_NOTA_ROMANEIO[r.nota.tipo as keyof typeof ROTULO_NOTA_ROMANEIO]})`,
                  })),
                ]}
              />
            </div>

            <div className="tauze-field-group">
              <label className="tauze-label">
                <Hash size={14} /> Número da Nota
              </label>
              <input
                className="tauze-input"
                type="text"
                value={formData.invoice_number}
                title="O número interno é gerado ao registrar. Não é o número da NF-e da SEFAZ."
                readOnly
                style={{ background: 'hsl(var(--bg-main))', opacity: 0.8 }}
              />
            </div>

            <div className="tauze-field-group">
              <label className="tauze-label">
                <Layers size={14} /> Série
              </label>
              <input
                className="tauze-input"
                type="text"
                value={formData.series}
                readOnly
                style={{ background: 'hsl(var(--bg-main))', opacity: 0.8 }}
              />
            </div>

            <div className="tauze-field-group">
              <label className="tauze-label">
                <FileDigit size={14} /> Modelo Fiscal
              </label>
              <SearchableSelect
                value={formData.modelo_fiscal}
                onChange={(val: any) => setFormData({ ...formData, modelo_fiscal: val })}
                options={[
                  { value: '55', label: '55 - NF-e (Normal)' },
                  { value: '65', label: '65 - NFC-e (Consumidor)' },
                  { value: '11', label: '11 - Produtor Rural' },
                  { value: '00', label: '00 - NFS-e (Serviço)' },
                ]}
              />
            </div>
          </div>

          {/* CONTROLE DO SISTEMA (VALOR TOTAL) MOVIDO PARA O PASSO 04 */}
        </section>

        <section className="tauze-form-section">
          <div className="tauze-section-header">
            <div className="tauze-section-badge">PASSO 02</div>
            <h4 className="tauze-section-title">Logística de Expedição</h4>
          </div>
          <div className="tauze-input-grid grid-col-4">
            <div className="tauze-field-group">
              <label className="tauze-label">
                <Truck size={14} /> Transportadora
              </label>
              <input
                className="tauze-input"
                type="text"
                placeholder="Vazio = o próprio remetente"
                value={formData.transport_company}
                onChange={(e) => setFormData({ ...formData, transport_company: e.target.value })}
              />
            </div>

            <div className="tauze-field-group">
              <label className="tauze-label">
                <Truck size={14} /> Transportadora (cadastro)
              </label>
              <SearchableSelect
                value={formData.transportadora_id}
                onChange={(val: any) => setFormData({ ...formData, transportadora_id: val })}
                options={[
                  { value: '', label: 'Sem cadastro' },
                  ...(transportadoras || []).map((c) => ({
                    value: String(c.id),
                    label: String(c.nome),
                  })),
                ]}
              />
            </div>

            <div className="tauze-field-group">
              <label className="tauze-label">
                <Package size={14} /> Valor do Frete (R$)
              </label>
              <CampoMoeda
                className="tauze-input"
                min="0"
                placeholder="0,00"
                value={formData.freight_value}
                onChange={(e) => setFormData({ ...formData, freight_value: e.target.value })}
              />
              {formData.freight_type === 'CIF' &&
                (parseFloat(formData.freight_value) || 0) > 0 &&
                !formData.transportadora_id && (
                  <span style={{ fontSize: 11, color: 'hsl(var(--warning))' }}>
                    Frete CIF (por sua conta): escolha a transportadora do cadastro para gerar a
                    conta a pagar.
                  </span>
                )}
            </div>

            <div className="tauze-field-group">
              <label className="tauze-label">
                <Package size={14} /> Frete por Conta
              </label>
              <SearchableSelect
                value={formData.freight_type}
                onChange={(val: any) => setFormData({ ...formData, freight_type: val })}
                options={[
                  { value: 'CIF', label: 'CIF (Remetente)' },
                  { value: 'FOB', label: 'FOB (Destinatário)' },
                ]}
              />
            </div>

            <div className="tauze-field-group">
              <label className="tauze-label">
                <Hash size={14} /> Placa do Veículo
              </label>
              <input
                className="tauze-input"
                type="text"
                placeholder="Ex: ABC-1234"
                value={formData.vehicle_plate}
                onChange={(e) =>
                  setFormData({ ...formData, vehicle_plate: e.target.value.toUpperCase() })
                }
              />
            </div>

            <div className="tauze-field-group">
              <label className="tauze-label">
                <Scale size={14} /> Peso Bruto Total (Kg)
              </label>
              <CampoNumero
                className="tauze-input"
                placeholder="Ex: 15000"
                value={formData.gross_weight}
                onChange={(e) => setFormData({ ...formData, gross_weight: e.target.value })}
              />
            </div>
          </div>
        </section>

        <section className="tauze-form-section">
          <div className="tauze-section-header">
            <h4 className="tauze-section-title">Funrural e documento fiscal (opcional)</h4>
          </div>
          <div className="tauze-input-grid grid-col-2">
            <div className="tauze-field-group">
              <label className="tauze-label">
                <input
                  type="checkbox"
                  checked={formData.funrural_retem}
                  onChange={(e) => {
                    const marcado = e.target.checked;
                    const sugestao =
                      marcado && aliquotaFunruralVenda
                        ? (
                            ((parseFloat(formData.total_value) || 0) * aliquotaFunruralVenda) /
                            100
                          ).toFixed(2)
                        : formData.funrural_valor;
                    setFormData({ ...formData, funrural_retem: marcado, funrural_valor: sugestao });
                  }}
                />{' '}
                Comprador retém Funrural
              </label>
              {formData.funrural_retem && (
                <>
                  <CampoMoeda
                    className="tauze-input"
                    min="0"
                    placeholder="Valor retido (R$)"
                    value={formData.funrural_valor}
                    onChange={(e) => setFormData({ ...formData, funrural_valor: e.target.value })}
                  />
                  <span style={{ fontSize: 11, color: 'hsl(var(--text-muted))' }}>
                    {aliquotaFunruralVenda
                      ? `Sugestão: ${aliquotaFunruralVenda}% da Configuração fiscal sobre o total da nota. Edite se o comprador reteve outro valor.`
                      : 'Informe o valor retido: a alíquota de venda não está na Configuração fiscal (Administração). Confirme o enquadramento com o contador.'}{' '}
                    Os títulos saem pelo valor líquido.
                  </span>
                </>
              )}
            </div>
            <div className="tauze-field-group">
              <label className="tauze-label">Chave de acesso (documento emitido no emissor)</label>
              <input
                className="tauze-input"
                type="text"
                inputMode="numeric"
                placeholder="44 dígitos"
                value={formatarChave(formData.chave_acesso)}
                onChange={(e) =>
                  setFormData({ ...formData, chave_acesso: somenteDigitos(e.target.value) })
                }
              />
              <span
                style={{
                  fontSize: 11,
                  color:
                    chaveStatus === 'ok'
                      ? 'hsl(var(--success))'
                      : chaveStatus === 'erro'
                        ? 'hsl(var(--danger))'
                        : 'hsl(var(--text-muted))',
                }}
              >
                {chaveStatus === 'ok' && '✓ Chave válida'}
                {chaveStatus === 'erro' && 'Dígito verificador não confere'}
                {chaveStatus === 'incompleta' && `${chaveDigitada.length}/44 dígitos`}
                {chaveStatus === 'vazia' &&
                  'Opcional: o sistema não emite a nota na SEFAZ; aqui só se anota o documento emitido fora.'}
              </span>
            </div>
            <div className="tauze-field-group">
              <label className="tauze-label">CFOP (4 dígitos)</label>
              <input
                className="tauze-input"
                type="text"
                inputMode="numeric"
                maxLength={4}
                placeholder="Ex: 5102"
                value={formData.cfop}
                onChange={(e) => setFormData({ ...formData, cfop: somenteDigitos(e.target.value) })}
              />
            </div>
            <div className="tauze-field-group">
              <label className="tauze-label">Data de autorização</label>
              <input
                className="tauze-input"
                type="date"
                value={formData.data_autorizacao}
                onChange={(e) => setFormData({ ...formData, data_autorizacao: e.target.value })}
              />
            </div>
          </div>
        </section>

        <section className="tauze-form-section">
          <div className="tauze-section-header">
            <div className="tauze-section-badge">PASSO 03</div>
            <h4 className="tauze-section-title">Itens e Saída de Estoque</h4>
          </div>
          <div className="tauze-input-grid grid-col-1">
            <InsumoEntryTable
              items={items}
              onChange={(items) => setItems(items)}
              companyId={formData.company_id}
              onPendingMatchesChange={setPendingMatches}
              operationType="output"
            />
            {pendingMatches > 0 && (
              <div
                style={{
                  margin: '12px 0 0',
                  padding: '10px 16px',
                  background: 'rgba(220,38,38,0.06)',
                  border: '1px solid rgba(220,38,38,0.25)',
                  borderRadius: '10px',
                  display: 'flex',
                  alignItems: 'center',
                  gap: '10px',
                }}
              >
                <AlertCircle size={14} color="#dc2626" style={{ flexShrink: 0 }} />
                <span style={{ fontSize: '12px', fontWeight: 700, color: '#dc2626' }}>
                  {pendingMatches} {pendingMatches === 1 ? 'item sem vínculo' : 'itens sem vínculo'}{' '}
                  com o catálogo — resolva antes de registrar a nota.
                </span>
              </div>
            )}
          </div>
        </section>

        {isServiceInvoice && (
          <section className="tauze-form-section">
            <div className="tauze-section-header" style={{ borderColor: 'rgba(99,102,241,0.3)' }}>
              <div
                className="tauze-section-badge"
                style={{ background: 'rgba(99,102,241,0.1)', color: 'rgb(99,102,241)' }}
              >
                Impostos
              </div>
              <h4 className="tauze-section-title">Retenções Tributárias na Fonte</h4>
            </div>
            <p style={{ margin: '0 0 10px', fontSize: 11, color: 'hsl(var(--text-muted))' }}>
              Reforma tributária: PIS e COFINS dão lugar à CBS a partir de 2027 e o ISS ao IBS
              (extinção gradual até 2033). Os campos abaixo seguem valendo na transição; confirme
              com o contador a retenção aplicável em cada ano.
            </p>
            <div
              className="tauze-input-grid"
              style={{ display: 'grid', gridTemplateColumns: 'repeat(7, 1fr)', gap: '12px' }}
            >
              <div className="tauze-field-group">
                <label
                  className="tauze-label"
                  style={{ fontWeight: '800', color: 'hsl(var(--text-muted))' }}
                >
                  ISS
                </label>
                <div style={{ position: 'relative', width: '100%' }}>
                  <span
                    style={{
                      position: 'absolute',
                      left: '10px',
                      top: '50%',
                      transform: 'translateY(-50%)',
                      fontSize: '11px',
                      fontWeight: '700',
                      color: 'hsl(var(--text-muted))',
                    }}
                  >
                    R$
                  </span>
                  <CampoMoeda
                    className="tauze-input"
                    placeholder="0.00"
                    value={formData.iss_retido}
                    onChange={(e) => setFormData({ ...formData, iss_retido: e.target.value })}
                    style={{ paddingLeft: '28px' }}
                  />
                </div>
              </div>
              <div className="tauze-field-group">
                <label
                  className="tauze-label"
                  style={{ fontWeight: '800', color: 'hsl(var(--text-muted))' }}
                >
                  IRRF
                </label>
                <div style={{ position: 'relative', width: '100%' }}>
                  <span
                    style={{
                      position: 'absolute',
                      left: '10px',
                      top: '50%',
                      transform: 'translateY(-50%)',
                      fontSize: '11px',
                      fontWeight: '700',
                      color: 'hsl(var(--text-muted))',
                    }}
                  >
                    R$
                  </span>
                  <CampoMoeda
                    className="tauze-input"
                    placeholder="0.00"
                    value={formData.irrf_retido}
                    onChange={(e) => setFormData({ ...formData, irrf_retido: e.target.value })}
                    style={{ paddingLeft: '28px' }}
                  />
                </div>
              </div>
              <div className="tauze-field-group">
                <label
                  className="tauze-label"
                  style={{ fontWeight: '800', color: 'hsl(var(--text-muted))' }}
                >
                  CSLL
                </label>
                <div style={{ position: 'relative', width: '100%' }}>
                  <span
                    style={{
                      position: 'absolute',
                      left: '10px',
                      top: '50%',
                      transform: 'translateY(-50%)',
                      fontSize: '11px',
                      fontWeight: '700',
                      color: 'hsl(var(--text-muted))',
                    }}
                  >
                    R$
                  </span>
                  <CampoMoeda
                    className="tauze-input"
                    placeholder="0.00"
                    value={formData.csll_retido}
                    onChange={(e) => setFormData({ ...formData, csll_retido: e.target.value })}
                    style={{ paddingLeft: '28px' }}
                  />
                </div>
              </div>
              <div className="tauze-field-group">
                <label
                  className="tauze-label"
                  style={{ fontWeight: '800', color: 'hsl(var(--text-muted))' }}
                >
                  PIS
                </label>
                <div style={{ position: 'relative', width: '100%' }}>
                  <span
                    style={{
                      position: 'absolute',
                      left: '10px',
                      top: '50%',
                      transform: 'translateY(-50%)',
                      fontSize: '11px',
                      fontWeight: '700',
                      color: 'hsl(var(--text-muted))',
                    }}
                  >
                    R$
                  </span>
                  <CampoMoeda
                    className="tauze-input"
                    placeholder="0.00"
                    value={formData.pis_retido}
                    onChange={(e) => setFormData({ ...formData, pis_retido: e.target.value })}
                    style={{ paddingLeft: '28px' }}
                  />
                </div>
              </div>
              <div className="tauze-field-group">
                <label
                  className="tauze-label"
                  style={{ fontWeight: '800', color: 'hsl(var(--text-muted))' }}
                >
                  COFINS
                </label>
                <div style={{ position: 'relative', width: '100%' }}>
                  <span
                    style={{
                      position: 'absolute',
                      left: '10px',
                      top: '50%',
                      transform: 'translateY(-50%)',
                      fontSize: '11px',
                      fontWeight: '700',
                      color: 'hsl(var(--text-muted))',
                    }}
                  >
                    R$
                  </span>
                  <CampoMoeda
                    className="tauze-input"
                    placeholder="0.00"
                    value={formData.cofins_retido}
                    onChange={(e) => setFormData({ ...formData, cofins_retido: e.target.value })}
                    style={{ paddingLeft: '28px' }}
                  />
                </div>
              </div>
              <div className="tauze-field-group">
                <label
                  className="tauze-label"
                  style={{ fontWeight: '800', color: 'hsl(var(--text-muted))' }}
                >
                  INSS
                </label>
                <div style={{ position: 'relative', width: '100%' }}>
                  <span
                    style={{
                      position: 'absolute',
                      left: '10px',
                      top: '50%',
                      transform: 'translateY(-50%)',
                      fontSize: '11px',
                      fontWeight: '700',
                      color: 'hsl(var(--text-muted))',
                    }}
                  >
                    R$
                  </span>
                  <CampoMoeda
                    className="tauze-input"
                    placeholder="0.00"
                    value={formData.inss_retido}
                    onChange={(e) => setFormData({ ...formData, inss_retido: e.target.value })}
                    style={{ paddingLeft: '28px' }}
                  />
                </div>
              </div>
              <div className="tauze-field-group">
                <label
                  className="tauze-label"
                  style={{
                    fontWeight: '800',
                    color: 'hsl(var(--danger))',
                  }}
                >
                  Total Retido
                </label>
                <div style={{ position: 'relative', width: '100%' }}>
                  <span
                    style={{
                      position: 'absolute',
                      left: '10px',
                      top: '50%',
                      transform: 'translateY(-50%)',
                      fontSize: '11px',
                      fontWeight: '700',
                      color: '#ef4444',
                    }}
                  >
                    -R$
                  </span>
                  <input
                    className="tauze-input"
                    type="text"
                    readOnly
                    disabled
                    value={decimal(totalWithholdings, 2)}
                    style={{
                      paddingLeft: '32px',
                      color: '#ef4444',
                      fontWeight: '800',
                      background: 'rgba(239, 68, 68, 0.05)',
                      borderColor: 'rgba(239, 68, 68, 0.2)',
                    }}
                  />
                </div>
              </div>
            </div>
          </section>
        )}

        <section className="tauze-form-section">
          <div className="tauze-section-header">
            <div className="tauze-section-badge">PASSO 04</div>
            <h4 className="tauze-section-title">Contas a Receber (Faturamento)</h4>
          </div>
          <div
            className="tauze-input-grid"
            style={{
              gridTemplateColumns:
                formData.payment_condition === 'prazo'
                  ? '1.5fr 1.5fr 1.5fr 1fr 1.2fr'
                  : '1.5fr 1fr 1fr 1.2fr',
            }}
          >
            <div className="tauze-field-group">
              <label
                className="tauze-label"
                style={{ display: 'flex', alignItems: 'center', gap: '8px' }}
              >
                <DollarSign size={14} />{' '}
                {isServiceInvoice ? 'Valor Líquido da Nota' : 'Total da Nota'}
              </label>
              <div style={{ position: 'relative' }}>
                <span
                  style={{
                    position: 'absolute',
                    left: '12px',
                    top: '50%',
                    transform: 'translateY(-50%)',
                    fontWeight: '900',
                    color: 'hsl(var(--success))',
                    fontSize: '18px',
                    letterSpacing: '-0.5px',
                  }}
                >
                  R$
                </span>
                <input
                  className="tauze-input"
                  type="text"
                  value={(isServiceInvoice
                    ? valorLiquido
                    : parseFloat(formData.total_value || '0')
                  ).toLocaleString('pt-BR', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}
                  readOnly
                  style={{
                    fontWeight: '900',
                    color: 'hsl(var(--success))',
                    fontSize: '18px',
                    height: '42px',
                    paddingLeft: '44px',
                    letterSpacing: '-0.5px',
                    background: 'hsl(var(--bg-main))',
                  }}
                />
              </div>
            </div>

            <div className="tauze-field-group">
              <label className="tauze-label">
                <Banknote size={14} /> Condição
              </label>
              <SearchableSelect
                value={formData.payment_condition}
                onChange={(val: any) => setFormData({ ...formData, payment_condition: val })}
                options={[
                  { value: 'vista', label: 'À Vista' },
                  { value: 'prazo', label: 'Parcelado / A Prazo' },
                ]}
              />
            </div>

            <div className="tauze-field-group">
              <label className="tauze-label">
                <CreditCard size={14} /> Meio de Pagamento
              </label>
              <SearchableSelect
                value={formData.payment_method}
                onChange={(val: any) => setFormData({ ...formData, payment_method: val })}
                options={[
                  { value: 'Boleto', label: 'Boleto Bancário' },
                  { value: 'Pix', label: 'Pix' },
                  { value: 'Transferência', label: 'Transferência Bancária' },
                ]}
              />
            </div>

            {formData.payment_condition === 'prazo' && (
              <div className="tauze-field-group">
                <label className="tauze-label">
                  <Hash size={14} /> Qtd. Parcelas
                </label>
                <CampoNumero
                  casas={0}
                  className="tauze-input"
                  min="1"
                  max="48"
                  value={formData.installments}
                  onChange={(e) =>
                    setFormData({ ...formData, installments: parseInt(e.target.value) || 1 })
                  }
                />
              </div>
            )}

            <div className="tauze-field-group" style={{ justifyContent: 'flex-end' }}>
              <label
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  gap: '8px',
                  background: 'hsl(var(--success)/0.05)',
                  padding: '0 16px',
                  height: '48px',
                  borderRadius: '14px',
                  border: '1px dashed hsl(var(--success)/0.3)',
                  cursor: 'pointer',
                  transition: 'all 0.2s',
                }}
              >
                <input
                  type="checkbox"
                  checked={formData.generate_financial}
                  onChange={handleGenerateFinancialChange}
                  style={{
                    width: '18px',
                    height: '18px',
                    cursor: 'pointer',
                    accentColor: 'hsl(var(--success))',
                    flexShrink: 0,
                  }}
                />
                <span
                  style={{
                    fontWeight: '700',
                    color: 'hsl(var(--success))',
                    fontSize: '11px',
                    lineHeight: 1.2,
                  }}
                >
                  Gerar Financeiro
                </span>
              </label>
            </div>
          </div>

          {formData.payment_condition === 'prazo' && installmentsList.length > 0 && (
            <div className="tauze-input-grid grid-col-1" style={{ marginTop: '16px' }}>
              <div className="tauze-field-group" style={{ padding: '8px 0' }}>
                <div
                  style={{
                    fontSize: '11px',
                    fontWeight: '800',
                    color: 'hsl(var(--text-muted))',
                    marginBottom: '12px',
                  }}
                >
                  Cronograma de Recebimentos (Boletos)
                </div>
                <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr 1fr', gap: '12px' }}>
                  {installmentsList.map((inst, index) => (
                    <div
                      key={inst.id}
                      style={{
                        display: 'flex',
                        alignItems: 'center',
                        gap: '8px',
                        background: 'hsl(var(--bg-card))',
                        padding: '8px',
                        borderRadius: '8px',
                        border: '1px solid hsl(var(--border))',
                      }}
                    >
                      <span
                        style={{
                          fontSize: '11px',
                          fontWeight: '800',
                          color: 'hsl(var(--success))',
                          width: '30px',
                        }}
                      >
                        {index + 1}ª
                      </span>
                      <DateInput
                        type="date"
                        className="tauze-input"
                        style={{ height: '32px', padding: '0 8px', fontSize: '12px', flex: 1 }}
                        value={inst.dueDate}
                        onChange={(e) => updateInstallment(inst.id, 'dueDate', e.target.value)}
                      />
                      <div style={{ position: 'relative', flex: 1 }}>
                        <span
                          style={{
                            position: 'absolute',
                            left: '8px',
                            top: '50%',
                            transform: 'translateY(-50%)',
                            fontSize: '10px',
                            fontWeight: '800',
                            color: 'hsl(var(--text-muted))',
                          }}
                        >
                          R$
                        </span>
                        <CampoNumero
                          className="tauze-input"
                          style={{
                            height: '32px',
                            padding: '0 8px 0 24px',
                            fontSize: '12px',
                            width: '100%',
                          }}
                          value={inst.value || ''}
                          onChange={(e) =>
                            updateInstallment(inst.id, 'value', parseFloat(e.target.value) || 0)
                          }
                        />
                      </div>
                    </div>
                  ))}
                </div>
                {(() => {
                  const isMatch =
                    installmentsList.reduce((acc, i) => acc + i.value, 0).toFixed(2) ===
                    baseTitulos.toFixed(2);
                  if (isMatch) {
                    return null;
                  }
                  return (
                    <div
                      style={{
                        marginTop: '16px',
                        textAlign: 'right',
                        fontSize: '11px',
                        fontWeight: '700',
                        color: 'hsl(var(--danger))',
                      }}
                    >
                      Soma das Parcelas:{' '}
                      {installmentsList
                        .reduce((acc, i) => acc + i.value, 0)
                        .toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })}
                      <span style={{ display: 'block', fontSize: '10px', marginTop: '4px' }}>
                        (Divergente do valor{' '}
                        {isServiceInvoice || funruralVenda > 0 ? 'líquido' : 'total'} da nota)
                      </span>
                    </div>
                  );
                })()}
              </div>
            </div>
          )}
        </section>

        <section className="tauze-form-section">
          <div className="tauze-section-header">
            <div className="tauze-section-badge">PASSO 05</div>
            <h4 className="tauze-section-title">Informações Adicionais</h4>
          </div>
          <div className="tauze-input-grid grid-col-1">
            <div className="tauze-field-group">
              <label className="tauze-label">
                <FileText size={14} /> Dados Adicionais
              </label>
              <textarea
                className="tauze-input tauze-textarea"
                placeholder="Informações complementares (ex: ICMS retido, observações do cliente)..."
                value={formData.description}
                onChange={(e) => setFormData({ ...formData, description: e.target.value })}
                style={{ minHeight: '60px' }}
              />
            </div>
          </div>
        </section>
      </SidePanel>
    </>
  );
};
