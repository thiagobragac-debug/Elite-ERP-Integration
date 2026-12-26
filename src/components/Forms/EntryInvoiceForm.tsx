import { lerTudo } from '../../utils/supabasePaging';
import { decimal } from '../../utils/format';
import { concordar } from '../../lib/concordar';
import { useConfirm } from '../../contexts/ConfirmContext';
import React, { useState, useEffect, useRef } from 'react';
import { useFormDraft } from '../../hooks/useFormDraft';
import { useConfigFiscal } from '../../hooks/useConfigFiscal';
import ReactDOM from 'react-dom';
import toast from 'react-hot-toast';
import { descontoQueFalta } from '../../pages/Purchasing/utils/descontoDoPedido';
import {
  Hash,
  Calendar,
  Building2,
  DollarSign,
  Layers,
  Barcode,
  CreditCard,
  Banknote,
  AlertTriangle,
  Lock,
  UploadCloud,
  ClipboardList,
  AlertCircle,
  FileDigit,
  Settings,
  Beef,
} from 'lucide-react';
import { CampoMoeda, CampoNumero } from '../../components/Form/CampoNumero';
import { SidePanel } from '../Layout/SidePanel';
import { InsumoEntryTable, type InsumoItem } from './InsumoEntryTable';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { SearchableSelect } from './SearchableSelect';
import { useCentrosCusto } from '../../pages/Finance/centrosCusto';
import {
  readNFeFile,
  nfeDateToInputDate,
  chaveNFeValida,
  type NFeImpostos,
} from '../../utils/parseNFeXML';
import { fetchCNPJData } from '../../utils/cnpj';
import { textoDivergenciasPedido } from '../../pages/Purchasing/utils/divergenciaPedido';
import { DateInput } from '../../components/Form/DateInput';
import { hojeBrasilia, hojeMaisDiasBrasilia } from '../../utils/date';

interface EntryInvoiceFormProps {
  isOpen: boolean;
  onClose: () => void;
  onSubmit: (data: any) => void;
  initialData?: any;
  actionId?: number;
}

// Data local (YYYY-MM-DD) calculada fora do render para manter a pureza
const todayLocalISO = () => hojeBrasilia();

export const EntryInvoiceForm: React.FC<EntryInvoiceFormProps> = ({
  isOpen,
  onClose,
  onSubmit,
  initialData,
  actionId,
}) => {
  const { activeTenantId, activeCompany, activeFarm, companies } = useTenant();
  const centrosCusto = useCentrosCusto();
  const { confirm } = useConfirm();
  const [loading, setLoading] = useState(false);
  const [suppliers, setSuppliers] = useState<any[]>([]);
  const [funruralAtivo, setFunruralAtivo] = useState(false);
  const [funruralAliquota, setFunruralAliquota] = useState('');
  // Configuração fiscal da empresa (Administração > Configuração fiscal) define a sugestão de retenção.
  const { config: cfgFiscal, informada: cfgFiscalInformada } = useConfigFiscal();
  useEffect(() => {
    if (!cfgFiscalInformada || !cfgFiscal) {
      return;
    }
    queueMicrotask(() => {
      // COM-18: só o adquirente pessoa jurídica retém; cliente PF ou sem configuração começa desligado
      setFunruralAtivo(cfgFiscal.tipo_pessoa === 'PJ' && cfgFiscal.funrural_retem_compra);
      if (cfgFiscal.funrural_aliquota_compra != null) {
        setFunruralAliquota(String(cfgFiscal.funrural_aliquota_compra));
      }
    });
  }, [cfgFiscalInformada, cfgFiscal?.funrural_retem_compra, cfgFiscal?.funrural_aliquota_compra]);
  const [adiantFornecedor, setAdiantFornecedor] = useState(0);
  const [items, setItems] = useState<InsumoItem[]>(initialData?.itens || []);

  const { formData, setFormData, clearDraft } = useFormDraft({
    key: `entry_invoice_form_${activeTenantId}`,
    initialState: {
      purchase_order_id: initialData?.purchase_order_id || '',
      recebimento_id: '',
      storage_location_id: initialData?.storage_location_id || '',
      is_xml_imported: initialData?.is_xml_imported || false,
      company_id: initialData?.company_id || activeCompany?.id || '',
      invoice_number: initialData?.invoice_number || '',
      series: initialData?.series || '1',
      supplier_id: initialData?.supplier_id || '',
      issue_date: initialData?.issue_date || todayLocalISO(),
      entry_date: initialData?.entry_date || todayLocalISO(),
      total_value: initialData?.total_value || '',
      modelo_fiscal: initialData?.modelo_fiscal || '55',
      nature_of_operation: initialData?.nature_of_operation || 'Compra para Uso e Consumo',
      xml_key: initialData?.xml_key || '',
      description: initialData?.description || '',
      // Frete e outras despesas da nota: rateados no custo dos itens (proporcional ao valor).
      freight: '',
      other_expenses: '',
      // COM-06: nota digitada à mão; no XML o IPI e o ICMS-ST vêm por item
      ipi_valor: '',
      icms_st_valor: '',
      cost_center: '',
      financial_category_id: '',
      discount: '',
      payment_condition: initialData?.payment_condition || 'vista',
      payment_method: initialData?.payment_method || 'Boleto',
      installments: initialData?.installments || 1,
      bank_account_id: initialData?.bank_account_id || '',
      generate_financial: initialData ? initialData.generate_financial : true,
      iss_retido: initialData?.iss_retido?.toString() || '0',
      irrf_retido: initialData?.irrf_retido?.toString() || '0',
      csll_retido: initialData?.csll_retido?.toString() || '0',
      pis_retido: initialData?.pis_retido?.toString() || '0',
      cofins_retido: initialData?.cofins_retido?.toString() || '0',
      inss_retido: initialData?.inss_retido?.toString() || '0',
    },
    isOpen,
    isEditMode: !!initialData,
    itensForaDoRascunho: true,
  });

  // Categoria financeira dos títulos da nota (PCT-16): vazia = o servidor deriva do item de maior valor.
  const [categoriasFin, setCategoriasFin] = useState<{ id: string; nome: string }[]>([]);
  useEffect(() => {
    if (!isOpen || !activeTenantId) {
      return;
    }
    let ativo = true;
    supabase
      .from('categorias_sistema')
      .select('id, nome, tipo_financeiro')
      .eq('tenant_id', activeTenantId)
      .eq('modulo', 'financeiro')
      .eq('is_active', true)
      .order('nome')
      .then(({ data }) => {
        if (ativo) {
          setCategoriasFin(
            ((data as any[]) || []).filter(
              (c) => c.tipo_financeiro !== 'RECEITA' && c.nome !== 'Compra de Animais'
            )
          );
        }
      });
    return () => {
      ativo = false;
    };
  }, [isOpen, activeTenantId]);
  const [installmentsList, setInstallmentsList] = useState<any[]>([]);
  const [motivoSemTitulo, setMotivoSemTitulo] = useState('');
  // Parcelas e vencimentos que o emitente informou no XML (<cobr><dup>).
  const [duplicatasXml, setDuplicatasXml] = useState<{ dVenc: string; vDup: number }[]>([]);
  // Impostos destacados no XML (ICMS, IPI, PIS, COFINS, ST e, se houver, CBS/IBS).
  const [impostosXml, setImpostosXml] = useState<NFeImpostos | null>(null);
  const [showFinancialConfirm, setShowFinancialConfirm] = useState(false);
  const [loteModalDismissed, setLoteModalDismissed] = useState(false);
  const [pendingMatches, setPendingMatches] = useState(0);
  const [supplierConfirmData, setSupplierConfirmData] = useState<{
    nfeEmit: any;
    formattedCnpj: string;
    fetchedData?: any;
  } | null>(null);

  // Detecta se a nota contém animais/gado (usa NCM fiscal como fonte da verdade, e regex como fallback)
  const animalRegex =
    /\b(bovino|bubalino|b[uú]fal[oa]|gado|nelore|angus|brahman|bezerro|novilho|boi|vaca|animal|rebanho|cabeça|cabeca)s?\b/i;
  const hasLivestockItems = items.some((item: any) => {
    // 1. Validação fiscal direta (NCM Capítulo 01 - Animais Vivos, ou 0102 - Bovinos)
    const ncmStr = String(item.xml_ncm || '').replace(/\D/g, '');
    if (ncmStr && (ncmStr.startsWith('0102') || ncmStr.startsWith('01'))) {
      return true;
    }
    // 2. Fallback de texto se a unidade de medida remeter a animal
    const unitStr = String(item.unidade || '').toUpperCase();
    if (
      (unitStr === 'CB' || unitStr === 'CABEÇA' || unitStr === 'KG') &&
      animalRegex.test(item.nome || '')
    ) {
      return true;
    }
    return false;
  });

  // Reseta estados secundários ao fechar o painel.
  // O reset do formData é gerenciado pelo useFormDraft (draft restaurado na próxima abertura).
  useEffect(() => {
    if (!isOpen && !initialData) {
      queueMicrotask(() => {
        setItems([]);
        setInstallmentsList([]);
        setDuplicatasXml([]);
        setShowFinancialConfirm(false);
        setLoteModalDismissed(false);
        setPendingMatches(0);
        setSupplierConfirmData(null);
      });
    }
  }, [isOpen]);

  // Edição: a nota já gerou estoque e contas a pagar. Só o cabeçalho que não afeta esses
  // lançamentos pode ser corrigido (série, emissão, chave, modelo, observações); número,
  // fornecedor, valor e itens ficam travados — para mudá-los, exclui-se e relança-se a nota.
  const isEdit = !!initialData;
  useEffect(() => {
    if (!isOpen || !initialData) {
      return;
    }
    queueMicrotask(() => {
      setFormData((prev) => ({
        ...prev,
        purchase_order_id: '',
        is_xml_imported: false,
        invoice_number: initialData.numero_nota || '',
        series: initialData.serie || '',
        supplier_id: initialData.fornecedor_id || '',
        issue_date: initialData.data_emissao || todayLocalISO(),
        entry_date: initialData.data_entrada || initialData.data_emissao || todayLocalISO(),
        total_value: initialData.valor_total != null ? String(initialData.valor_total) : '',
        modelo_fiscal: initialData.modelo_fiscal || '55',
        xml_key: initialData.chave_xml || '',
        description: initialData.observacoes || '',
      }));
      setItems([]);
      setInstallmentsList([]);
    });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [isOpen, initialData]);

  // EST-29: despesa sem item de estoque pode ir para o custo de um lote (item estocável já vira
  // custo na baixa; apropriar aqui contaria duas vezes).
  const podeApropriar =
    !isEdit &&
    !!formData.generate_financial &&
    items.length > 0 &&
    items.every((i) => i.is_storable === false || i.tipo === 'servico');
  const [destinos, setDestinos] = useState<{ value: string; label: string }[]>([]);
  const [destinoCusto, setDestinoCusto] = useState('');
  const fazendaDaNota = activeFarm?.id;
  // o destino do custo vale só para a nota em que foi escolhido
  const chaveDestino = `${isOpen}|${fazendaDaNota}|${initialData?.id ?? ''}`;
  const [destinoDaChave, setDestinoDaChave] = useState(chaveDestino);
  if (destinoDaChave !== chaveDestino) {
    setDestinoDaChave(chaveDestino);
    setDestinoCusto('');
  }
  useEffect(() => {
    if (!podeApropriar || !fazendaDaNota) {
      return;
    }
    let ativo = true;
    const buscar = (tabela: 'lotes' | 'pastos') =>
      supabase
        .from(tabela)
        .select('id, nome')
        .eq('fazenda_id', fazendaDaNota)
        .is('deleted_at', null)
        .order('nome');
    // máquinas não têm exclusão lógica: a baixada fica com status inactive
    const maquinasAtivas = supabase
      .from('maquinas')
      .select('id, nome')
      .eq('fazenda_id', fazendaDaNota)
      .neq('status', 'inactive')
      .order('nome');
    Promise.all([buscar('lotes'), buscar('pastos'), maquinasAtivas]).then(
      ([lotes, pastos, maquinas]) => {
        if (!ativo) {
          return;
        }
        const opcoes = (tipo: string, rotulo: string, r: { data: unknown }) =>
          ((r.data as { id: string; nome: string }[] | null) || []).map((x) => ({
            value: `${tipo}:${x.id}`,
            label: `${rotulo}: ${x.nome}`,
          }));
        setDestinos([
          ...opcoes('lote', 'Lote', lotes),
          ...opcoes('pasto', 'Pasto', pastos),
          ...opcoes('maquina', 'Máquina', maquinas),
        ]);
      }
    );
    return () => {
      ativo = false;
    };
  }, [podeApropriar, fazendaDaNota]);

  const isServiceInvoice =
    formData.modelo_fiscal === '00' || items.some((item) => item.tipo === 'servico');

  // COM-17: pessoa física não retém tributo federal na contratação de serviço (o ISS segue a lei municipal)
  const semFederal = cfgFiscalInformada && cfgFiscal?.tipo_pessoa === 'PF';
  const federal = (v: string) => (semFederal ? 0 : parseFloat(v) || 0);
  const totalWithholdings =
    (parseFloat(formData.iss_retido) || 0) +
    federal(formData.irrf_retido) +
    federal(formData.csll_retido) +
    federal(formData.pis_retido) +
    federal(formData.cofins_retido) +
    federal(formData.inss_retido);

  const valorLiquido = Math.max(0, (parseFloat(formData.total_value) || 0) - totalWithholdings);

  // Funrural/SENAR: compra de produtor rural PESSOA FÍSICA. O comprador retém e recolhe à Receita;
  // o fornecedor recebe o valor da nota menos a retenção (o custo do estoque segue o bruto).
  const fornecedorSel = suppliers.find((s) => String(s.id) === String(formData.supplier_id));
  const isProdutorPF = !!fornecedorSel?.produtor_rural && fornecedorSel?.tipo_pessoa === 'PF';
  const fornecedorSelId = fornecedorSel?.id;
  // Adiantamento pago a este fornecedor e ainda não compensado (aviso; compensa-se em Financeiro).
  useEffect(() => {
    if (!activeTenantId || !fornecedorSelId) {
      queueMicrotask(() => setAdiantFornecedor(0));
      return;
    }
    let ativo = true;
    supabase
      .from('adiantamentos')
      .select('valor, valor_utilizado')
      .eq('tenant_id', activeTenantId)
      .eq('tipo', 'FORNECEDOR')
      .eq('status', 'ABERTO')
      .eq('parceiro_id', fornecedorSelId)
      .then(({ data }) => {
        if (ativo) {
          setAdiantFornecedor(
            (data || []).reduce(
              (t, a) => t + Number(a.valor || 0) - Number(a.valor_utilizado || 0),
              0
            )
          );
        }
      });
    return () => {
      ativo = false;
    };
  }, [activeTenantId, fornecedorSelId]);
  const funruralPct = Math.min(Math.max(parseFloat(funruralAliquota) || 0, 0), 5);
  const funruralValor =
    funruralAtivo && isProdutorPF && !isServiceInvoice
      ? Math.round((parseFloat(formData.total_value) || 0) * funruralPct) / 100
      : 0;

  const generateInstallments = () => {
    const count = formData.installments;
    const baseValue =
      (isServiceInvoice ? valorLiquido : parseFloat(formData.total_value) || 0) - funruralValor;
    const valuePerInstallment = parseFloat((baseValue / count).toFixed(2));
    const newList = [];

    for (let i = 1; i <= count; i++) {
      newList.push({
        id: i,
        dueDate: hojeMaisDiasBrasilia(30 * i),
        value:
          i === count
            ? parseFloat((baseValue - valuePerInstallment * (count - 1)).toFixed(2))
            : valuePerInstallment,
      });
    }
    setInstallmentsList(newList);
  };

  // Handle installment generation
  useEffect(() => {
    if (
      formData.payment_condition === 'prazo' &&
      duplicatasXml.length > 0 &&
      Number(formData.installments) === duplicatasXml.length
    ) {
      // Mesmo número de parcelas do XML: usa os vencimentos do emitente. Com Funrural,
      // a retenção é abatida proporcionalmente (a soma fecha em total − retenção).
      const somaDup = duplicatasXml.reduce((a, d) => a + d.vDup, 0);
      const alvo = parseFloat(
        ((parseFloat(formData.total_value) || somaDup) - funruralValor).toFixed(2)
      );
      const fator = funruralValor > 0 && somaDup > 0 ? alvo / somaDup : 1;
      let acumulado = 0;
      const lista = duplicatasXml.map((d, i) => {
        const ultimo = i === duplicatasXml.length - 1;
        const valor =
          funruralValor > 0
            ? ultimo
              ? parseFloat((alvo - acumulado).toFixed(2))
              : parseFloat((d.vDup * fator).toFixed(2))
            : d.vDup;
        acumulado += valor;
        return { id: i + 1, dueDate: d.dVenc, value: valor };
      });
      queueMicrotask(() => setInstallmentsList(lista));
    } else if (formData.payment_condition === 'prazo' && formData.total_value) {
      queueMicrotask(() => generateInstallments());
    } else {
      queueMicrotask(() => setInstallmentsList([]));
    }
  }, [
    formData.payment_condition,
    formData.installments,
    duplicatasXml,
    formData.total_value,
    formData.iss_retido,
    formData.irrf_retido,
    formData.csll_retido,
    formData.pis_retido,
    formData.cofins_retido,
    formData.inss_retido,
    isServiceInvoice,
    valorLiquido,
    funruralValor,
  ]);

  // Trocou o fornecedor: a retenção volta ao padrão da empresa (Configuração fiscal; sem ela: ligada, 1,5%).
  const compradorPJ = cfgFiscalInformada && cfgFiscal?.tipo_pessoa === 'PJ';
  const cfgRetem = compradorPJ ? cfgFiscal?.funrural_retem_compra : false;
  const cfgAliq = cfgFiscalInformada ? cfgFiscal?.funrural_aliquota_compra : undefined;
  useEffect(() => {
    queueMicrotask(() => {
      setFunruralAtivo(cfgRetem ?? false);
      setFunruralAliquota(cfgAliq != null ? String(cfgAliq) : '');
    });
  }, [formData.supplier_id, cfgRetem, cfgAliq]);

  const updateInstallment = (id: number, field: string, value: any) => {
    setInstallmentsList((prev) =>
      prev.map((inst) => (inst.id === id ? { ...inst, [field]: value } : inst))
    );
  };

  const fetchSuppliers = async () => {
    const { data } = await lerTudo<any>(
      supabase
        .from('parceiros')
        .select('id, nome, produtor_rural, tipo_pessoa')
        .eq('tenant_id', activeTenantId)
        .eq('is_supplier', true)
        .eq('status', 'ATIVO')
        .order('nome')
        .order('id')
    );
    if (data) {
      setSuppliers(data);
    }
  };

  useEffect(() => {
    if (activeTenantId) {
      queueMicrotask(() => {
        fetchSuppliers();
      });
    }
  }, [activeTenantId]);

  const checkOrCreateSupplier = async (nfeEmit: any) => {
    if (!nfeEmit) {
      return;
    }
    try {
      const cleanCnpj = (nfeEmit.CNPJ || nfeEmit.CPF || '').replace(/\D/g, '');
      if (!cleanCnpj) {
        return;
      }

      const formatCNPJ = (cnpj: string): string => {
        const clean = cnpj.replace(/\D/g, '');
        if (clean.length === 11) {
          return clean.replace(/^(\d{3})(\d{3})(\d{3})(\d{2})$/, '$1.$2.$3-$4');
        }
        if (clean.length !== 14) {
          return clean;
        }
        return clean.replace(/^(\d{2})(\d{3})(\d{3})(\d{4})(\d{2})$/, '$1.$2.$3/$4-$5');
      };

      const formattedCnpj = formatCNPJ(cleanCnpj);

      // Search database for any partner with this CNPJ/CPF (either clean or formatted)
      const { data: matchedSupplier } = await supabase
        .from('parceiros')
        .select('id, nome, is_supplier')
        .eq('tenant_id', activeTenantId)
        .or(`cnpj_cpf.eq.${cleanCnpj},cnpj_cpf.eq.${formattedCnpj}`)
        .maybeSingle();

      if (matchedSupplier) {
        if (matchedSupplier.is_supplier) {
          setFormData((prev) => ({ ...prev, supplier_id: matchedSupplier.id }));
          toast.success(`Fornecedor vinculado: ${matchedSupplier.nome}`);
        } else {
          // Já existe cadastrado mas não é fornecedor (ex: cliente/parceiro comum). Marcamos como fornecedor para unificar.
          const { error: updateError } = await supabase
            .from('parceiros')
            .update({ is_supplier: true })
            .eq('id', matchedSupplier.id)
            .eq('tenant_id', activeTenantId);

          if (updateError) {
            console.error('Error updating partner to supplier:', updateError);
            toast.error('Erro ao unificar parceiro como fornecedor.');
          } else {
            toast.success(`Parceiro existente unificado como fornecedor: ${matchedSupplier.nome}`);
            await fetchSuppliers();
            setFormData((prev) => ({ ...prev, supplier_id: matchedSupplier.id }));
          }
        }
      } else {
        let fetchedData: any = null;
        if (cleanCnpj.length === 14) {
          try {
            fetchedData = await fetchCNPJData(cleanCnpj);
          } catch (e) {
            console.warn('Erro ao buscar dados do CNPJ na API externa:', e);
          }
        }

        const finalName = fetchedData?.razao_social || nfeEmit.xNome || 'PRESTADOR DE SERVIÇO';
        const finalFantasia = fetchedData?.nome_fantasia || nfeEmit.xFant || finalName;

        setSupplierConfirmData({
          nfeEmit: {
            ...nfeEmit,
            xNome: finalName,
            xFant: finalFantasia,
          },
          formattedCnpj,
          fetchedData,
        });
      }
    } catch (err) {
      console.error('Error checking or creating supplier:', err);
    }
  };

  const cadastrandoFornecedor = useRef(false);
  const handleConfirmRegisterSupplier = async () => {
    if (!supplierConfirmData) {
      return;
    }
    const { nfeEmit, formattedCnpj, fetchedData } = supplierConfirmData;
    // dois toques antes de a janela sumir chamavam isto duas vezes
    if (cadastrandoFornecedor.current) {
      return;
    }
    cadastrandoFornecedor.current = true;
    setSupplierConfirmData(null);

    try {
      const insertPayload = {
        tenant_id: activeTenantId,
        nome: nfeEmit.xNome,
        fantasia: nfeEmit.xFant || nfeEmit.xNome,
        cnpj_cpf: formattedCnpj,
        inscricao_estadual: nfeEmit.IE || '',
        is_supplier: true,
        status: 'ATIVO',
        cep: fetchedData?.cep || '',
        tipo_logradouro: fetchedData?.tipo_logradouro || '',
        logradouro: fetchedData?.logradouro || '',
        numero: fetchedData?.numero || '',
        complemento: fetchedData?.complemento || '',
        bairro: fetchedData?.bairro || '',
        cidade: fetchedData?.municipio || '',
        estado: fetchedData?.uf || '',
        email: fetchedData?.email || '',
        telefone: fetchedData?.telefone || '',
      };

      const { data: newSupplier, error: insertError } = await supabase
        .from('parceiros')
        .insert([insertPayload])
        .select()
        .single();

      if (insertError) {
        console.error('Error inserting supplier:', insertError);
        toast.error('Erro ao cadastrar fornecedor automaticamente.');
      } else if (newSupplier) {
        toast.success(`Fornecedor ${newSupplier.nome} cadastrado com sucesso!`);
        await fetchSuppliers();
        setFormData((prev) => ({ ...prev, supplier_id: newSupplier.id }));
      }
    } catch (err) {
      console.error('Error registering supplier:', err);
    } finally {
      // eslint-disable-next-line require-atomic-updates -- trava anti-duplo-envio: reset deliberado ao fim do await
      cadastrandoFornecedor.current = false;
    }
  };

  const handleCancelRegisterSupplier = () => {
    setSupplierConfirmData(null);
    setFormData((prev) => ({ ...prev, supplier_id: '' }));
    toast.error('Associe o XML a um fornecedor manualmente ou efetue o cadastro.');
  };

  useEffect(() => {
    if (items.length > 0 && !formData.is_xml_imported) {
      const total =
        items.reduce((acc, item) => acc + (Number(item.total) || 0), 0) +
        (parseFloat(formData.freight) || 0) +
        (parseFloat(formData.other_expenses) || 0) +
        // COM-06: IPI e ICMS-ST digitados fazem parte do total da nota
        (parseFloat(formData.ipi_valor) || 0) +
        (parseFloat(formData.icms_st_valor) || 0) -
        (parseFloat(formData.discount) || 0);
      setFormData((prev) => ({ ...prev, total_value: total.toFixed(2) }));
    }
  }, [
    items,
    formData.is_xml_imported,
    formData.freight,
    formData.other_expenses,
    formData.ipi_valor,
    formData.icms_st_valor,
    formData.discount,
  ]);

  // O pedido de compra não gera financeiro (ele só formaliza a compra): o contas a pagar nasce
  // sempre da nota. Antes uma tabela falsa (OC-001/OC-002) decidia isso.
  const isFinancialDisabledByOrder = false;

  // Pedidos liberados (e ainda não recebidos) para vincular à nota.
  // COM-05: conferência da nota contra o pedido vinculado, ao vivo (a trava definitiva está no servidor)
  const [divergenciasPedido, setDivergenciasPedido] = useState<string[]>([]);
  useEffect(() => {
    const pedidoId = formData.purchase_order_id;
    const tenantId = activeFarm?.tenantId || activeTenantId;
    if (!pedidoId || !tenantId || items.length === 0) {
      return;
    }
    const timer = setTimeout(async () => {
      const { data, error } = await supabase.rpc('rpc_conferir_nota_pedido', {
        p_tenant_id: tenantId,
        p_pedido_id: pedidoId,
        p_itens: items.map((i) => ({
          produto_id: i.produto_id,
          quantidade: i.quantidade,
          embalagem_fator: i.embalagem_fator ?? 1,
          preco_unitario: i.preco_unitario,
        })),
        p_frete: parseFloat(formData.freight) || 0,
      });
      if (error || !Array.isArray(data)) {
        setDivergenciasPedido([]);
        return;
      }
      setDivergenciasPedido(textoDivergenciasPedido(data));
    }, 500);
    return () => clearTimeout(timer);
  }, [formData.purchase_order_id, formData.freight, items, activeFarm?.tenantId, activeTenantId]);
  const [pedidosAbertos, setPedidosAbertos] = useState<any[]>([]);
  useEffect(() => {
    if (!isOpen || !activeTenantId || initialData) {
      return;
    }
    supabase
      .from('pedidos_compra')
      .select(
        'id, numero_pedido, fornecedor_id, valor_total, itens, frete_valor, desconto, centro_custo, parceiros(nome)'
      )
      .eq('tenant_id', activeTenantId)
      .in('status', ['ordered', 'partial'])
      .order('created_at', { ascending: false })
      .limit(200)
      .then(({ data }) => setPedidosAbertos(data || []));
  }, [isOpen, activeTenantId, initialData]);

  // EST-06: conferências físicas do pedido ainda sem nota (vazio se o recurso não existe no banco)
  const [recebimentos, setRecebimentos] = useState<any[]>([]);
  useEffect(() => {
    const pedidoId = formData.purchase_order_id;
    let vivo = true;
    const buscar = async () => {
      const { data } = pedidoId
        ? await supabase
            .from('recebimentos_compra' as any)
            .select('id, data_recebimento, observacao')
            .eq('tenant_id', activeTenantId)
            .eq('pedido_id', pedidoId)
            .eq('status', 'PENDENTE')
            .order('created_at')
        : { data: [] };
      if (vivo) {
        const pendentes = (data || []) as any[];
        setRecebimentos(pendentes);
        // o que foi contado na descarga é o padrão; "recebimento direto" fica a um clique
        if (pendentes.length > 0) {
          setFormData((prev) => ({ ...prev, recebimento_id: String(pendentes[0].id) }));
        }
      }
    };
    void buscar();
    return () => {
      vivo = false;
    };
  }, [formData.purchase_order_id, activeTenantId]);

  const vincularPedido = async (id: string) => {
    setFormData((prev) => ({ ...prev, recebimento_id: '' }));
    const pedido = pedidosAbertos.find((pd) => String(pd.id) === String(id));
    if (!pedido) {
      setFormData((prev) => ({ ...prev, purchase_order_id: '' }));
      return;
    }
    setFormData((prev) => ({
      ...prev,
      purchase_order_id: String(pedido.id),
      supplier_id: pedido.fornecedor_id || prev.supplier_id,
      freight: pedido.frete_valor ? String(pedido.frete_valor) : prev.freight,
      // EST-11: a nota nasce com o centro de custo do pedido (que veio da solicitação).
      cost_center: prev.cost_center || pedido.centro_custo || '',
    }));
    let itensPedido: any[] = Array.isArray(pedido.itens) ? pedido.itens : [];
    // Recebimento parcial: o que já chegou em notas anteriores deste pedido sai da lista, e a nota
    // nova traz só o que ainda falta.
    const { data: jaRecebido } = await supabase
      .from('notas_entrada_itens')
      .select(
        'produto_id, quantidade, quantidade_estoque, embalagem_fator, notas_entrada!inner(pedido_id)'
      )
      .eq('tenant_id', activeTenantId)
      .eq('notas_entrada.pedido_id', pedido.id);
    const recebido: Record<string, number> = {};
    (jaRecebido || []).forEach((r: any) => {
      // Em unidade-base (kg, un...): a nota pode vir em embalagem diferente da do pedido.
      const base = Number(
        r.quantidade_estoque ?? Number(r.quantidade || 0) * Number(r.embalagem_fator || 1)
      );
      recebido[r.produto_id] = (recebido[r.produto_id] || 0) + base;
    });
    itensPedido = itensPedido
      .map((it: any) => {
        // falta na embalagem do pedido: (pedido em base - recebido em base) / fator
        const fator = Number(it.embalagem_fator || 1) || 1;
        const falta = Math.max(
          0,
          Math.round((Number(it.quantidade || 0) - (recebido[it.produto_id] || 0) / fator) * 1e4) /
            1e4
        );
        return { ...it, quantidade: falta, total: falta * Number(it.preco_unitario || 0) };
      })
      .filter((it: any) => it.quantidade > 0);
    // O desconto combinado no pedido vem para a nota; em recebimento parcial, só o que as outras não usaram.
    const { data: notasDoPedido } = await supabase
      .from('notas_entrada')
      .select('desconto')
      .eq('tenant_id', activeTenantId)
      .eq('pedido_id', pedido.id);
    const desconto = descontoQueFalta(pedido.desconto, notasDoPedido || []);
    setFormData((prev) =>
      prev.is_xml_imported ? prev : { ...prev, discount: desconto > 0 ? String(desconto) : '' }
    );
    if (itensPedido.length > 0) {
      // Itens do pedido viram itens da nota: o recebimento é conferir e informar depósito/lote.
      setItems(
        itensPedido.map((it: any) => ({
          id: Math.random().toString(36).slice(2, 11),
          produto_id: it.produto_id || '',
          nome: it.nome || '',
          quantidade: Number(it.quantidade) || 0,
          unidade: it.unidade || 'UN',
          embalagem_id: it.embalagem_id || undefined,
          embalagem_fator: it.embalagem_fator || undefined,
          embalagem_nome: it.embalagem_nome || undefined,
          preco_unitario: Number(it.preco_unitario) || 0,
          despesa_adicional: Number(it.despesa_adicional) || 0,
          desconto: Number(it.desconto) || 0,
          deposito_id: it.deposito_id || '',
          total: Number(it.total) || 0,
          match_status: 'manual',
          tipo: it.tipo || undefined,
          is_storable: it.is_storable ?? undefined,
        }))
      );
    }
    toast.success(
      `Pedido #${pedido.numero_pedido} vinculado. Confira as quantidades (só o que falta receber) e informe o depósito.`
    );
  };

  // ----------------------------------------------------------------
  // IMPORTAÇÃO REAL DE XML NF-e (browser-side via DOMParser)
  // ----------------------------------------------------------------
  const handleXMLDoubleClick = () => {
    if (formData.is_xml_imported) {
      return;
    }

    const input = document.createElement('input');
    input.type = 'file';
    input.accept = '.xml,text/xml,application/xml';
    input.style.display = 'none';
    document.body.appendChild(input);

    input.onchange = async (e: any) => {
      const file: File = e.target.files[0];
      if (!file) {
        document.body.removeChild(input);
        return;
      }

      const loadingToast = toast.loading(`Lendo ${file.name}...`);
      try {
        const nfe = await readNFeFile(file);

        // COM-16: nota complementar ou de devolução não é compra
        if (nfe.finNFe === '2' || nfe.finNFe === '4') {
          throw new Error(
            nfe.finNFe === '4'
              ? 'nota de devolução: não é compra.'
              : 'nota complementar: não é compra; lance o complemento como ajuste.'
          );
        }
        if (nfe.chNFe && !chaveNFeValida(nfe.chNFe)) {
          toast('A chave de acesso do XML não passa na conferência do dígito verificador.', {
            icon: '⚠️',
            duration: 6000,
          });
        }
        if (!nfe.cStat || !['100', '150'].includes(nfe.cStat)) {
          toast('XML sem protocolo de autorização da SEFAZ (cStat 100).', {
            icon: '⚠️',
            duration: 6000,
          });
        }
        {
          // nota destinada a outro CNPJ/CPF: confirma antes de importar
          const dig = (v?: string) => (v || '').replace(/\D/g, '');
          const destDoc0 = dig(nfe.dest?.CNPJ || nfe.dest?.CPF);
          const emitDoc0 = dig(nfe.emit?.CNPJ || nfe.emit?.CPF);
          const docsCliente = new Set(
            [
              ...(companies || []).map((c: any) => dig(c.document)),
              ...((activeFarm as any)?.document ? [dig((activeFarm as any).document)] : []),
            ].filter(Boolean)
          );
          const emitidaPelaEmpresa = !!emitDoc0 && docsCliente.has(emitDoc0);
          if (
            destDoc0 &&
            docsCliente.size > 0 &&
            !docsCliente.has(destDoc0) &&
            !emitidaPelaEmpresa &&
            !(await confirm({
              title: 'Nota de outro destinatário',
              description: `Esta nota é destinada a ${nfe.dest?.xNome || ''} (${destDoc0}), não à sua empresa. Importar mesmo assim?`,
              confirmText: 'Importar',
              cancelText: 'Cancelar',
            }))
          ) {
            toast.dismiss(loadingToast);
            return;
          }
        }

        // Avisa sobre warnings não-fatais
        if (nfe.warnings?.length) {
          nfe.warnings.forEach((w) => toast(w, { icon: '⚠️' }));
        }

        // Preenche os campos do formulário com dados reais da NF-e
        setFormData((prev) => ({
          ...prev,
          is_xml_imported: true,
          xml_key: nfe.chNFe || '',
          invoice_number: nfe.nNF,
          series: nfe.serie,
          modelo_fiscal: nfe.modelo || '55',
          nature_of_operation: nfe.natOp || prev.nature_of_operation,
          issue_date: nfeDateToInputDate(nfe.dhEmi),
          total_value: nfe.vNF.toString(),
          description: nfe.infAdic || prev.description,
          freight: nfe.vFrete ? String(nfe.vFrete) : '',
          // seguro (vSeg) e outras despesas entram no custo
          other_expenses: nfe.vOutro || nfe.vSeg ? String((nfe.vOutro || 0) + (nfe.vSeg || 0)) : '',
          discount: nfe.vDesc ? String(nfe.vDesc) : '',
          // Cobrança do XML: já vem a prazo, com o número de parcelas do emitente.
          ...(nfe.duplicatas && nfe.duplicatas.length > 0
            ? { payment_condition: 'prazo', installments: nfe.duplicatas.length }
            : {}),
        }));
        setDuplicatasXml((nfe.duplicatas || []).map((d) => ({ dVenc: d.dVenc, vDup: d.vDup })));
        setImpostosXml(nfe.impostos || null);

        // Converte os itens reais da NF-e para o formato do InsumoItem
        const xmlItems: InsumoItem[] = nfe.itens.map((item) => ({
          id: `xml-${item.nItem}-${Date.now()}`,
          produto_id: '',
          nome: item.xProd,
          quantidade: item.qCom,
          unidade: item.uCom,
          preco_unitario: item.vUnCom,
          // COM-06: IPI e ICMS-ST do item entram no custo, salvo empresa que credita esses impostos
          despesa_adicional: cfgFiscal?.credita_ipi_st_compras
            ? 0
            : Math.round(((item.impostos?.vIPI || 0) + (item.impostos?.vST || 0)) * 100) / 100,
          desconto: 0,
          deposito_id: '',
          total:
            item.vProd +
            (cfgFiscal?.credita_ipi_st_compras
              ? 0
              : Math.round(((item.impostos?.vIPI || 0) + (item.impostos?.vST || 0)) * 100) / 100),
          // COM-16: a unidade do fornecedor é guardada; a conversão vem depois do vínculo com o produto
          xml_unidade: item.uCom,
          xml_quantidade: item.qCom,
          lote: item.lote,
          data_validade: item.validade,
          // Campos XML para o matching inteligente
          xml_product_code: item.cProd,
          xml_product_name: item.xProd,
          xml_ncm: item.NCM,
          xml_impostos: item.impostos,
          match_status: 'unmatched' as const,
        }));

        setItems(xmlItems);
        toast.success(
          concordar(`NF-e importada com sucesso! ${nfe.itens.length} item(s) carregados.`),
          {
            id: loadingToast,
            duration: 3000,
          }
        );
        // Nota emitida pelo próprio comprador em nome do produtor rural: o emitente
        // é a empresa do tenant e o fornecedor real é o destinatário (CPF/CNPJ do produtor).
        const onlyDigits = (v?: string) => (v || '').replace(/\D/g, '');
        const emitDoc = onlyDigits(nfe.emit?.CNPJ || nfe.emit?.CPF);
        const emitidaPeloComprador =
          !!emitDoc && (companies || []).some((c) => onlyDigits(c.document) === emitDoc);
        const destDoc = onlyDigits(nfe.dest?.CNPJ || nfe.dest?.CPF);
        if (emitidaPeloComprador && destDoc && destDoc !== emitDoc) {
          toast('Nota emitida pela sua empresa: o destinatário foi usado como fornecedor.', {
            duration: 5000,
          });
          await checkOrCreateSupplier(nfe.dest);
        } else {
          await checkOrCreateSupplier(nfe.emit);
        }
      } catch (err: any) {
        toast.error(`Erro ao ler o XML: ${err.message || 'Arquivo inválido ou não é uma NF-e.'}`, {
          id: loadingToast,
          duration: 7000,
        });
      } finally {
        document.body.removeChild(input);
      }
    };

    input.click();
  };

  // A consulta direta à SEFAZ exige certificado digital e contrato com um provedor fiscal; até lá
  // a importação é pelo arquivo XML (duplo clique no campo da chave).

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
    // O botão do painel não dispara a validação nativa (`required`): confere aqui. Antes dava
    // para lançar nota sem número, sem fornecedor e sem itens.
    if (!isEdit) {
      if (!String(formData.invoice_number || '').trim()) {
        toast.error('Informe o número da nota fiscal.');
        return;
      }
      if (!formData.supplier_id) {
        toast.error('Selecione o fornecedor emissor da nota.');
        return;
      }
      if (
        funruralAtivo &&
        isProdutorPF &&
        !isServiceInvoice &&
        !(parseFloat(funruralAliquota) > 0)
      ) {
        toast.error(
          'Informe a alíquota do Funrural/SENAR (ou desligue a retenção). A empresa pode deixar um padrão em Administração > Configuração fiscal.'
        );
        return;
      }
      if (!formData.issue_date) {
        toast.error('Informe a data de emissão.');
        return;
      }
      if (formData.issue_date > todayLocalISO()) {
        toast.error('A data de emissão não pode ser futura.');
        return;
      }
      const semProduto = items.filter((item) => !item.produto_id);
      if (items.length === 0 || semProduto.length === items.length) {
        toast.error('Adicione pelo menos um item com produto à nota.');
        return;
      }
      if (semProduto.length > 0) {
        toast.error('Há linhas sem produto. Preencha ou remova antes de lançar a nota.');
        return;
      }
      if (
        (parseFloat(formData.freight) || 0) < 0 ||
        (parseFloat(formData.other_expenses) || 0) < 0
      ) {
        toast.error('Frete e outras despesas não podem ser negativos.');
        return;
      }
      if (items.some((item) => !(Number(item.quantidade) > 0) || Number(item.preco_unitario) < 0)) {
        toast.error(
          'Confira os itens: quantidade deve ser maior que zero e preço não pode ser negativo.'
        );
        return;
      }
      if (!(parseFloat(formData.total_value) > 0)) {
        toast.error('O valor total da nota deve ser maior que zero.');
        return;
      }
    } else if (!formData.issue_date) {
      toast.error('Informe a data de emissão.');
      return;
    }
    // EST-08: nota sem título a pagar precisa dizer por quê (já paga ou outro meio).
    if (
      !isEdit &&
      !formData.generate_financial &&
      !isFinancialDisabledByOrder &&
      !motivoSemTitulo.trim()
    ) {
      toast.error('Sem título a pagar: informe o motivo (já paga ou outro meio).');
      return;
    }
    if (!isEdit) {
      if (items.some((i) => i.unidade_pendente)) {
        toast.error(
          'Há item com unidade do XML sem conversão (ex.: SC x kg). Informe quantas unidades do cadastro tem a embalagem.'
        );
        return;
      }
      // COM-06: o total da nota precisa fechar com itens + despesas; pergunta antes de gravar
      const somaItens = items.reduce((s, i) => s + (Number(i.total) || 0), 0);
      const esperado =
        somaItens +
        (parseFloat(formData.freight) || 0) +
        (parseFloat(formData.other_expenses) || 0) +
        (parseFloat(formData.ipi_valor) || 0) +
        (parseFloat(formData.icms_st_valor) || 0) -
        (parseFloat(formData.discount) || 0);
      const totalNota = parseFloat(formData.total_value) || 0;
      if (
        !isServiceInvoice &&
        Math.abs(totalNota - esperado) > 0.05 &&
        !(await confirm({
          title: 'Total não confere',
          description: `O total da nota (R$ ${decimal(totalNota, 2)}) não fecha com os itens (R$ ${decimal(esperado, 2)}). Lançar assim mesmo?`,
          confirmText: 'Lançar',
          cancelText: 'Revisar',
        }))
      ) {
        return;
      }
    }
    setLoading(true);
    try {
      // COM-16: embalagem informada à mão (SC = 25 kg) passa a existir no produto
      for (const it of items.filter((i) => i.embalagem_nova && i.produto_id && i.embalagem_fator)) {
        const { data: nova } = await supabase
          .from('produto_embalagens')
          .insert({
            tenant_id: activeTenantId,
            produto_id: it.produto_id,
            descricao: `${it.xml_unidade} ${it.embalagem_fator} ${it.unidade}`,
            fator: it.embalagem_fator,
          })
          .select('id')
          .maybeSingle();
        if (nova?.id) {
          it.embalagem_id = nova.id;
        }
      }
      await onSubmit({
        ...formData,
        frete: parseFloat(formData.freight) || 0,
        outras_despesas:
          (parseFloat(formData.other_expenses) || 0) +
          (parseFloat(formData.ipi_valor) || 0) +
          (parseFloat(formData.icms_st_valor) || 0),
        desconto: parseFloat(formData.discount) || 0,
        itens: items,
        installmentsList,
        ...(!formData.generate_financial && motivoSemTitulo.trim()
          ? {
              description: [formData.description, `Sem título a pagar: ${motivoSemTitulo.trim()}`]
                .filter(Boolean)
                .join(' | '),
            }
          : {}),
        impostos_xml: impostosXml,
        iss_retido: isServiceInvoice ? parseFloat(formData.iss_retido) || 0 : 0,
        irrf_retido: isServiceInvoice ? federal(formData.irrf_retido) : 0,
        csll_retido: isServiceInvoice ? federal(formData.csll_retido) : 0,
        pis_retido: isServiceInvoice ? federal(formData.pis_retido) : 0,
        cofins_retido: isServiceInvoice ? federal(formData.cofins_retido) : 0,
        inss_retido: isServiceInvoice ? federal(formData.inss_retido) : 0,
        valor_liquido: isServiceInvoice ? valorLiquido : parseFloat(formData.total_value) || 0,
        // O servidor recalcula a retenção; aqui só vai a alíquota (e o valor, p/ a parcela à vista).
        funrural_aliquota: funruralValor > 0 ? funruralPct : 0,
        funrural_valor: funruralValor,
        destino_custo: podeApropriar ? destinoCusto || null : null,
      });
      clearDraft();
      onClose();
    } catch (error) {
      console.error('Error submitting invoice:', error);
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
              Tem certeza que deseja registrar esta Entrada de Nota SEM gerar os títulos
              financeiros? As obrigações no Contas a Pagar não serão criadas automaticamente.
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

  const supplierConfirmOverlay = supplierConfirmData
    ? ReactDOM.createPortal(
        <div
          role="dialog"
          aria-modal="true"
          aria-label="Fornecedor não cadastrado"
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
              maxWidth: '440px',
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
                  background: 'hsl(var(--primary)/0.1)',
                  display: 'flex',
                  alignItems: 'center',
                  justifyContent: 'center',
                  color: 'hsl(var(--primary))',
                }}
              >
                <Building2 size={20} />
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
                  Fornecedor não cadastrado
                </h3>
                <p style={{ margin: 0, fontSize: '12px', color: 'hsl(var(--text-muted))' }}>
                  Cadastro automático disponível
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
              O fornecedor{' '}
              <strong style={{ color: 'hsl(var(--primary))' }}>
                "{supplierConfirmData.nfeEmit.xNome}"
              </strong>{' '}
              (CNPJ/CPF: {supplierConfirmData.formattedCnpj}) não foi encontrado no banco de dados.
              Deseja cadastrá-lo automaticamente?
            </p>
            <div style={{ display: 'flex', gap: '12px', justifyContent: 'flex-end' }}>
              <button
                type="button"
                onClick={handleCancelRegisterSupplier}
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
                Ignorar
              </button>
              <button
                type="button"
                onClick={handleConfirmRegisterSupplier}
                style={{
                  padding: '10px 16px',
                  borderRadius: '10px',
                  border: 'none',
                  background: 'hsl(var(--primary))',
                  color: 'hsl(var(--primary-foreground))',
                  cursor: 'pointer',
                  fontWeight: 700,
                  fontSize: '13px',
                }}
              >
                Cadastrar Agora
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
      {supplierConfirmOverlay}
      <SidePanel
        isOpen={isOpen}
        onClose={() => {
          if (showFinancialConfirm) {
            setShowFinancialConfirm(false);
          } else if (supplierConfirmData) {
            setSupplierConfirmData(null);
          } else {
            onClose();
          }
        }}
        onCancel={() => {
          clearDraft();
          setShowFinancialConfirm(false);
          setSupplierConfirmData(null);
          onClose();
        }}
        onSubmit={handleSubmit}
        title={initialData ? 'Editar Nota Fiscal' : 'Entrada de Nota Fiscal'}
        subtitle="Registro blindado de documentos fiscais e atualização de estoque"
        icon={Barcode}
        loading={loading}
        submitLabel={initialData ? 'Salvar Alterações' : 'Processar Entrada'}
        submitDisabled={pendingMatches > 0}
        submitDisabledHint="Resolva os itens sem vínculo antes de salvar"
        size="xxlarge"
      >
        {isEdit && (
          <div
            role="note"
            style={{
              margin: '0 0 16px',
              padding: '12px 16px',
              borderRadius: '12px',
              border: '1px solid hsl(var(--warning) / 0.4)',
              background: 'hsl(var(--warning) / 0.08)',
              fontSize: '13px',
              lineHeight: 1.5,
              color: 'hsl(var(--text-main))',
            }}
          >
            Esta nota já deu entrada no estoque e gerou o contas a pagar. Aqui você corrige série,
            data de emissão, chave de acesso, modelo e observações. Para mudar número, fornecedor,
            valor ou itens, exclua a nota e lance de novo — a exclusão estorna o estoque e remove as
            parcelas em aberto.
          </div>
        )}

        {/* IMPORTAÇÃO E METADADOS FUNDIDOS NO PASSO 01 */}
        <section className="tauze-form-section">
          <div
            className="tauze-section-header"
            style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}
          >
            <div style={{ display: 'flex', alignItems: 'center', gap: '12px' }}>
              <div className="tauze-section-badge">PASSO 01</div>
              <h4 className="tauze-section-title">Metadados Fiscais</h4>
            </div>
            {formData.is_xml_imported ? (
              <div
                style={{
                  fontSize: '11px',
                  fontWeight: '800',
                  color: 'hsl(var(--success))',
                  display: 'flex',
                  alignItems: 'center',
                  gap: '4px',
                  background: 'hsl(var(--success)/0.1)',
                  padding: '4px 8px',
                  borderRadius: '4px',
                }}
              >
                <Lock size={12} /> Dados blindados
              </div>
            ) : (
              <div
                style={{
                  fontSize: '11px',
                  fontWeight: '800',
                  color: 'hsl(var(--warning))',
                  display: 'flex',
                  alignItems: 'center',
                  gap: '4px',
                  background: 'hsl(var(--warning)/0.1)',
                  padding: '4px 8px',
                  borderRadius: '4px',
                }}
              >
                <AlertTriangle size={12} /> Digitação manual
              </div>
            )}
          </div>

          {/* BANNER DE DETECÇÃO DE GADO */}
          {hasLivestockItems && !loteModalDismissed && (
            <div
              style={{
                background: 'hsl(var(--warning)/0.08)',
                border: '1px solid hsl(var(--warning)/0.3)',
                borderRadius: '12px',
                padding: '14px 18px',
                marginBottom: '16px',
                display: 'flex',
                alignItems: 'center',
                gap: '12px',
              }}
            >
              <div
                style={{
                  width: '36px',
                  height: '36px',
                  borderRadius: '10px',
                  background: 'hsl(var(--warning)/0.15)',
                  display: 'flex',
                  alignItems: 'center',
                  justifyContent: 'center',
                  color: 'hsl(var(--warning))',
                  flexShrink: 0,
                }}
              >
                <Beef size={18} />
              </div>
              <div style={{ flex: 1 }}>
                <p
                  style={{
                    margin: 0,
                    fontSize: '13px',
                    fontWeight: 800,
                    color: 'hsl(var(--text-main))',
                  }}
                >
                  🐂 Esta nota parece conter animais
                </p>
                <p style={{ margin: '2px 0 0', fontSize: '11px', color: 'hsl(var(--text-muted))' }}>
                  Animal precisa de brinco e ficha individual. Registre a compra em Rebanho ›
                  Compras: lá nascem o lote, os animais e o contas a pagar. Aqui a nota só deve
                  conter insumos e serviços.
                </p>
              </div>
              <div style={{ display: 'flex', gap: '8px', flexShrink: 0 }}>
                <button
                  type="button"
                  onClick={() => window.open('/rebanho/compras', '_blank')}
                  style={{
                    padding: '8px 14px',
                    borderRadius: '8px',
                    background: 'hsl(var(--warning))',
                    border: 'none',
                    color: '#000',
                    fontSize: '11px',
                    fontWeight: 800,
                    cursor: 'pointer',
                  }}
                >
                  Abrir Compras de Animais
                </button>
                <button
                  type="button"
                  onClick={() => setLoteModalDismissed(true)}
                  style={{
                    padding: '8px 14px',
                    borderRadius: '8px',
                    background: 'transparent',
                    border: '1px solid hsl(var(--border))',
                    color: 'hsl(var(--text-muted))',
                    fontSize: '11px',
                    fontWeight: 700,
                    cursor: 'pointer',
                  }}
                >
                  Ignorar
                </button>
              </div>
            </div>
          )}

          {/* CARD BLINDADO OU ABERTO */}
          <div style={{ opacity: formData.is_xml_imported ? 0.85 : 1 }}>
            <div
              className="tauze-input-grid"
              style={{
                gridTemplateColumns: '1.2fr 1.2fr 0.8fr 1.2fr 1.2fr',
                gap: '16px',
                marginBottom: '16px',
              }}
            >
              {/* Row 1 */}
              <div className="tauze-field-group" style={{ minWidth: 0 }}>
                <label className="tauze-label">
                  <Building2 size={14} /> Empresa Destino
                </label>
                <SearchableSelect
                  value={formData.company_id}
                  onChange={(val: any) => setFormData({ ...formData, company_id: val })}
                  options={[
                    { value: '', label: 'Selecione...' },
                    ...(companies || []).map((c) => ({
                      value: String(c.id),
                      label: String(c.name),
                    })),
                  ]}
                />
              </div>

              <div className="tauze-field-group" style={{ minWidth: 0 }}>
                <label className="tauze-label">
                  <Settings size={14} /> Natureza da Operação
                </label>
                <SearchableSelect
                  value={formData.nature_of_operation}
                  onChange={(val: any) => setFormData({ ...formData, nature_of_operation: val })}
                  options={[
                    {
                      value: 'Compra para Industrialização',
                      label: 'Compra para Industrialização',
                    },
                    { value: 'Compra para Uso e Consumo', label: 'Compra para Uso e Consumo' },
                    { value: 'Compra para Comercialização', label: 'Compra para Comercialização' },
                    {
                      value: 'Compra para Ativo Imobilizado',
                      label: 'Compra para Ativo Imobilizado',
                    },
                    { value: 'Devolução de Venda', label: 'Devolução de Venda' },
                  ]}
                />
              </div>

              <div className="tauze-field-group" style={{ minWidth: 0 }}>
                <label className="tauze-label">
                  <Calendar size={14} /> Emissão
                </label>
                <DateInput
                  className="tauze-input"
                  type="date"
                  value={formData.issue_date}
                  onChange={(e) => setFormData({ ...formData, issue_date: e.target.value })}
                  readOnly={formData.is_xml_imported}
                  required
                />
              </div>

              <div className="tauze-field-group" style={{ gridColumn: 'span 2', minWidth: 0 }}>
                <label
                  className="tauze-label"
                  style={{
                    color: 'hsl(var(--brand))',
                    display: 'flex',
                    justifyContent: 'space-between',
                    alignItems: 'center',
                  }}
                  title="Dê um duplo clique no campo para importar o arquivo XML"
                >
                  <span style={{ display: 'flex', alignItems: 'center', gap: '6px' }}>
                    <UploadCloud size={14} /> Importar XML
                  </span>
                  {formData.xml_key?.length === 44 && (
                    <span
                      style={{
                        fontSize: '10px',
                        background: 'hsl(var(--brand)/0.1)',
                        color: 'hsl(var(--brand))',
                        padding: '2px 6px',
                        borderRadius: '4px',
                        fontWeight: 800,
                      }}
                    >
                      NF-e
                    </span>
                  )}
                  {formData.xml_key?.length === 50 && (
                    <span
                      style={{
                        fontSize: '10px',
                        background: 'hsl(var(--warning)/0.1)',
                        color: 'hsl(var(--warning))',
                        padding: '2px 6px',
                        borderRadius: '4px',
                        fontWeight: 800,
                      }}
                    >
                      NFS-e
                    </span>
                  )}
                </label>
                <div style={{ display: 'flex', gap: '8px' }}>
                  <input
                    className="tauze-input"
                    type="text"
                    placeholder="Chave ou duplo clique p/ arquivo..."
                    value={formData.xml_key}
                    onChange={(e) =>
                      setFormData({ ...formData, xml_key: e.target.value.replace(/\D/g, '') })
                    }
                    onDoubleClick={isEdit ? undefined : handleXMLDoubleClick}
                    readOnly={formData.is_xml_imported}
                    style={{ flex: 1, cursor: formData.is_xml_imported ? 'default' : 'pointer' }}
                    title={
                      formData.is_xml_imported
                        ? ''
                        : 'Dê um duplo clique para fazer upload do arquivo XML'
                    }
                  />
                </div>
              </div>

              {/* Row 2 */}
              <div className="tauze-field-group" style={{ minWidth: 0 }}>
                <label className="tauze-label">
                  <Building2 size={14} /> Fornecedor Emissor
                </label>
                {formData.is_xml_imported || isEdit ? (
                  <div
                    className="tauze-input"
                    style={{
                      display: 'flex',
                      alignItems: 'center',
                      background: 'hsl(var(--bg-main))',
                      overflow: 'hidden',
                      minWidth: 0,
                    }}
                    title={
                      suppliers.find((s) => String(s.id) === String(formData.supplier_id))?.nome ||
                      'Fornecedor XML...'
                    }
                  >
                    <span
                      style={{
                        overflow: 'hidden',
                        textOverflow: 'ellipsis',
                        whiteSpace: 'nowrap',
                        width: '100%',
                        minWidth: 0,
                      }}
                    >
                      {suppliers.find((s) => String(s.id) === String(formData.supplier_id))?.nome ||
                        'Fornecedor XML...'}
                    </span>
                  </div>
                ) : (
                  <SearchableSelect
                    value={formData.supplier_id}
                    onChange={(val: any) => setFormData({ ...formData, supplier_id: val })}
                    options={[
                      { value: '', label: 'Selecione o parceiro...' },
                      ...(suppliers || []).map((s) => ({
                        value: String(s.id),
                        label: String(s.nome),
                      })),
                    ]}
                  />
                )}
              </div>

              <div className="tauze-field-group" style={{ minWidth: 0 }}>
                <label className="tauze-label">
                  <Hash size={14} /> Número da Nota
                </label>
                <input
                  className="tauze-input"
                  type="text"
                  placeholder="Ex: 000.123..."
                  value={formData.invoice_number}
                  onChange={(e) => setFormData({ ...formData, invoice_number: e.target.value })}
                  readOnly={formData.is_xml_imported || isEdit}
                  required
                />
              </div>

              <div className="tauze-field-group" style={{ minWidth: 0 }}>
                <label className="tauze-label">
                  <Layers size={14} /> Série
                </label>
                <input
                  className="tauze-input"
                  type="text"
                  placeholder="1"
                  value={formData.series}
                  onChange={(e) => setFormData({ ...formData, series: e.target.value })}
                  readOnly={formData.is_xml_imported}
                  required
                />
              </div>

              <div className="tauze-field-group" style={{ minWidth: 0 }}>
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

              <div className="tauze-field-group" style={{ minWidth: 0 }}>
                <label className="tauze-label" style={{ color: 'hsl(var(--warning))' }}>
                  <ClipboardList size={14} /> Vincular Ordem de Compra
                </label>
                <SearchableSelect
                  value={formData.purchase_order_id}
                  onChange={(val: any) => vincularPedido(String(val || ''))}
                  options={[
                    { value: '', label: 'Sem vínculo (compra avulsa)' },
                    ...pedidosAbertos.map((pd) => ({
                      value: String(pd.id),
                      label: `#${pd.numero_pedido} · ${pd.parceiros?.nome || 'Fornecedor'} · ${Number(pd.valor_total || 0).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })}`,
                    })),
                  ]}
                />
              </div>

              {!isEdit && recebimentos.length > 0 && (
                <div className="tauze-field-group" style={{ minWidth: 0 }}>
                  <label className="tauze-label">
                    <ClipboardList size={14} /> Recebimento conferido
                  </label>
                  <SearchableSelect
                    value={formData.recebimento_id}
                    onChange={(val: any) =>
                      setFormData((prev) => ({ ...prev, recebimento_id: String(val || '') }))
                    }
                    options={[
                      { value: '', label: 'Recebimento direto (entra o que está na nota)' },
                      ...recebimentos.map((r) => ({
                        value: String(r.id),
                        label: `${new Date(`${r.data_recebimento}T12:00:00`).toLocaleDateString('pt-BR')} ${r.observacao || ''}`,
                      })),
                    ]}
                  />
                  {formData.recebimento_id && (
                    <small>
                      O estoque entra pelo que foi contado, no depósito e lote conferidos.
                    </small>
                  )}
                </div>
              )}
            </div>
          </div>
        </section>

        {!isEdit && (
          <section className="tauze-form-section">
            <div className="tauze-section-header">
              <div className="tauze-section-badge">PASSO 02</div>
              <h4 className="tauze-section-title">Conferência de Estoque (Itens)</h4>
            </div>

            <div className="tauze-input-grid grid-col-1">
              {formData.purchase_order_id && items.length > 0 && divergenciasPedido.length > 0 && (
                <div role="alert" className="tauze-alert warning" style={{ marginBottom: 12 }}>
                  <strong>A nota diverge do pedido:</strong>
                  <ul style={{ margin: '6px 0 0 18px' }}>
                    {divergenciasPedido.map((d) => (
                      <li key={d}>{d}</li>
                    ))}
                  </ul>
                  <small>
                    Quem tem a ação aprovar em compras pode lançar mesmo assim; fica registrado.
                  </small>
                </div>
              )}
              <InsumoEntryTable
                key={`entry-table-${formData.is_xml_imported ? 'xml' : 'manual'}-${items.length}`}
                items={items}
                onChange={setItems}
                companyId={formData.company_id}
                supplierId={formData.supplier_id || undefined}
                onPendingMatchesChange={setPendingMatches}
                operationType="entry"
                captureLote
              />
              <div
                style={{
                  display: 'grid',
                  gridTemplateColumns: 'repeat(auto-fit, minmax(200px, 1fr))',
                  gap: '16px',
                  marginTop: '16px',
                }}
              >
                <div className="tauze-field-group">
                  <label className="tauze-label">Frete da nota (R$)</label>
                  <CampoMoeda
                    className="tauze-input"
                    min="0"
                    placeholder="0,00"
                    value={formData.freight}
                    onChange={(e) => setFormData({ ...formData, freight: e.target.value })}
                    readOnly={formData.is_xml_imported}
                    title="Entra no custo dos itens, proporcional ao valor de cada um"
                  />
                </div>
                <div className="tauze-field-group">
                  <label className="tauze-label">Outras despesas (R$)</label>
                  <CampoMoeda
                    className="tauze-input"
                    min="0"
                    placeholder="0,00"
                    value={formData.other_expenses}
                    onChange={(e) => setFormData({ ...formData, other_expenses: e.target.value })}
                    readOnly={formData.is_xml_imported}
                    title="Seguro, taxas etc. — entram no custo dos itens, proporcional ao valor"
                  />
                </div>
                {!formData.is_xml_imported && (
                  <>
                    <div className="tauze-field-group">
                      <label className="tauze-label">IPI (R$)</label>
                      <CampoMoeda
                        className="tauze-input"
                        min="0"
                        placeholder="0,00"
                        value={formData.ipi_valor}
                        onChange={(e) => setFormData({ ...formData, ipi_valor: e.target.value })}
                        title="Entra no custo dos itens (empresa que não aproveita crédito de IPI)"
                      />
                    </div>
                    <div className="tauze-field-group">
                      <label className="tauze-label">ICMS-ST (R$)</label>
                      <CampoMoeda
                        className="tauze-input"
                        min="0"
                        placeholder="0,00"
                        value={formData.icms_st_valor}
                        onChange={(e) =>
                          setFormData({ ...formData, icms_st_valor: e.target.value })
                        }
                        title="Entra no custo dos itens (substituição tributária)"
                      />
                    </div>
                  </>
                )}
                <div className="tauze-field-group">
                  <label className="tauze-label">Desconto da nota (R$)</label>
                  <CampoMoeda
                    className="tauze-input"
                    min="0"
                    placeholder="0,00"
                    value={formData.discount}
                    onChange={(e) => setFormData({ ...formData, discount: e.target.value })}
                    readOnly={formData.is_xml_imported}
                    title="Reduz o custo dos itens, proporcional ao valor de cada um"
                  />
                </div>
                <div className="tauze-field-group">
                  <label className="tauze-label">Centro de custo (para onde vai o gasto)</label>
                  <SearchableSelect
                    value={formData.cost_center}
                    onChange={(val: any) => setFormData({ ...formData, cost_center: val })}
                    options={[
                      { value: '', label: 'Não definido' },
                      ...(formData.cost_center &&
                      !centrosCusto.opcoes.some((o) => o.value === formData.cost_center)
                        ? [{ value: formData.cost_center, label: formData.cost_center }]
                        : []),
                      ...centrosCusto.opcoes,
                    ]}
                  />
                </div>
                {podeApropriar && destinos.length > 0 && (
                  <div className="tauze-field-group">
                    <label className="tauze-label">Apropriar o custo a</label>
                    <SearchableSelect
                      value={destinoCusto}
                      onChange={(val: any) => setDestinoCusto(val)}
                      options={[{ value: '', label: 'Não apropriar' }, ...destinos]}
                    />
                  </div>
                )}
              </div>
              {adiantFornecedor > 0 && (
                <div
                  style={{
                    margin: '12px 0 0',
                    padding: '10px 14px',
                    borderRadius: 10,
                    border: '1px dashed hsl(var(--brand)/0.4)',
                    fontSize: 13,
                  }}
                >
                  Há{' '}
                  <strong>
                    {adiantFornecedor.toLocaleString('pt-BR', {
                      style: 'currency',
                      currency: 'BRL',
                    })}
                  </strong>{' '}
                  de adiantamento pago a este fornecedor. Depois de lançar a nota, compense o valor
                  contra o título em Financeiro &gt; Adiantamentos. A nota segue pelo valor cheio.
                </div>
              )}
              {isProdutorPF && !isServiceInvoice && (
                <div
                  style={{
                    margin: '12px 0 0',
                    padding: '12px 16px',
                    background: 'hsl(var(--brand)/0.05)',
                    border: '1px dashed hsl(var(--brand)/0.3)',
                    borderRadius: '12px',
                    display: 'flex',
                    alignItems: 'center',
                    gap: '16px',
                    flexWrap: 'wrap',
                  }}
                >
                  <label
                    style={{ display: 'flex', alignItems: 'center', gap: '8px', cursor: 'pointer' }}
                  >
                    <input
                      type="checkbox"
                      checked={funruralAtivo}
                      onChange={(e) => setFunruralAtivo(e.target.checked)}
                      style={{ width: '18px', height: '18px', accentColor: 'hsl(var(--brand))' }}
                    />
                    <span style={{ fontWeight: 700, fontSize: '12px' }}>
                      Reter Funrural/SENAR (produtor rural pessoa física)
                    </span>
                  </label>
                  {funruralAtivo && (
                    <>
                      <div style={{ display: 'flex', alignItems: 'center', gap: '6px' }}>
                        <span style={{ fontSize: '11px', fontWeight: 700 }}>
                          Alíquota total (%)
                        </span>
                        <CampoNumero
                          casas={2}
                          className="tauze-input"
                          min="0"
                          max="5"
                          value={funruralAliquota}
                          onChange={(e) => setFunruralAliquota(e.target.value)}
                          style={{ width: '80px', height: '32px' }}
                          title="Informe a alíquota total (Funrural + RAT + SENAR). A empresa pode deixar um padrão em Administração > Configuração fiscal."
                        />
                      </div>
                      <span style={{ fontSize: '11px', color: 'hsl(var(--text-muted))' }}>
                        Retenção{' '}
                        {funruralValor.toLocaleString('pt-BR', {
                          style: 'currency',
                          currency: 'BRL',
                        })}{' '}
                        — o fornecedor recebe{' '}
                        {Math.max(
                          0,
                          (parseFloat(formData.total_value) || 0) - funruralValor
                        ).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })}
                        ; a retenção vira um título a recolher à Receita (vence dia 20 do mês
                        seguinte).
                      </span>
                    </>
                  )}
                </div>
              )}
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
                    {pendingMatches}{' '}
                    {pendingMatches === 1 ? 'item sem vínculo' : 'itens sem vínculo'} com o catálogo
                    — resolva antes de processar a entrada.
                  </span>
                </div>
              )}
            </div>
          </section>
        )}

        {!isEdit && isServiceInvoice && (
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
            {(() => {
              // LC 214/2025: PIS/COFINS deixam de existir em 2027 (viram CBS); ISS/ICMS caem de 2029 a 2032 e
              // acabam em 2033 (viram IBS). O aviso acompanha o ano da emissão da nota.
              const ano =
                Number(String(formData.issue_date || '').slice(0, 4)) || new Date().getFullYear();
              const alertas: string[] = [];
              if (ano >= 2027) {
                alertas.push(
                  'PIS e COFINS foram extintos em 2027 (substituídos pela CBS): só preencha retenção de PIS/COFINS em nota de competência anterior.'
                );
              }
              if (ano >= 2033) {
                alertas.push(
                  'ISS e ICMS foram extintos em 2033 (substituídos pelo IBS): só preencha retenção de ISS em nota de competência anterior.'
                );
              } else if (ano >= 2029) {
                alertas.push(
                  'ISS e ICMS estão em redução gradual (2029 a 2032) e convivem com o IBS: confirme com o contador a retenção do ISS.'
                );
              }
              const legado = alertas.length > 0;
              return (
                <p
                  role={legado ? 'alert' : undefined}
                  style={{
                    margin: '0 0 10px',
                    fontSize: 11,
                    color: legado ? '#b45309' : 'hsl(var(--text-muted))',
                    fontWeight: legado ? 600 : 400,
                  }}
                >
                  {legado
                    ? `Tributos em extinção (nota de ${ano}): ${alertas.join(' ')} Retenção de CBS/IBS na fonte depende de regulamento próprio: confirme com o contador antes de lançar.`
                    : 'Reforma tributária: PIS e COFINS dão lugar à CBS a partir de 2027 e o ISS ao IBS (extinção gradual até 2033). Os campos abaixo seguem valendo na transição; confirme com o contador a retenção aplicável em cada ano.'}
                </p>
              );
            })()}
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
                    placeholder="0,00"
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
                    placeholder="0,00"
                    value={formData.irrf_retido}
                    disabled={semFederal}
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
                    placeholder="0,00"
                    value={formData.csll_retido}
                    disabled={semFederal}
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
                    placeholder="0,00"
                    value={formData.pis_retido}
                    disabled={semFederal}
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
                    placeholder="0,00"
                    value={formData.cofins_retido}
                    disabled={semFederal}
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
                    placeholder="0,00"
                    value={formData.inss_retido}
                    disabled={semFederal}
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

        {!isEdit && (
          <section className="tauze-form-section">
            <div className="tauze-section-header">
              <div className="tauze-section-badge">PASSO 03</div>
              <h4 className="tauze-section-title">Contas a Pagar</h4>
            </div>
            <div
              className="tauze-input-grid"
              style={{
                gridTemplateColumns:
                  formData.payment_condition === 'prazo'
                    ? '1.5fr 1.5fr 1.5fr 1fr 2fr 1.2fr'
                    : '1.5fr 1fr 1fr 1.5fr 1.2fr',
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
                  <CampoMoeda
                    className="tauze-input"
                    placeholder="0,00"
                    value={isServiceInvoice ? valorLiquido : formData.total_value}
                    onChange={(e) => setFormData({ ...formData, total_value: e.target.value })}
                    readOnly={formData.is_xml_imported || isServiceInvoice}
                    required
                    style={{
                      fontWeight: '900',
                      color: 'hsl(var(--success))',
                      fontSize: '18px',
                      height: '42px',
                      paddingLeft: '44px',
                      letterSpacing: '-0.5px',
                      background:
                        formData.is_xml_imported || isServiceInvoice
                          ? 'hsl(var(--bg-main))'
                          : 'transparent',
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
                    { value: 'Boleto', label: 'Boleto' },
                    { value: 'Pix', label: 'Pix' },
                    { value: 'Transferência', label: 'Transferência' },
                    { value: 'Cartão de Crédito', label: 'Cartão de Crédito' },
                    { value: 'Dinheiro', label: 'Dinheiro' },
                  ]}
                />
              </div>

              <div className="tauze-field-group">
                <label className="tauze-label">Categoria financeira</label>
                <SearchableSelect
                  value={formData.financial_category_id}
                  onChange={(val: any) => setFormData({ ...formData, financial_category_id: val })}
                  options={[
                    { value: '', label: 'Automática (pelo item de maior valor)' },
                    ...categoriasFin.map((c) => ({ value: c.id, label: c.nome })),
                  ]}
                />
              </div>

              {formData.payment_condition === 'prazo' && (
                <div className="tauze-field-group">
                  <label className="tauze-label">
                    <Hash size={14} /> Parcelas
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

              {/* COM-17: a conta é escolhida na baixa do título; aqui ela era descartada */}
              <div className="tauze-field-group" style={{ justifyContent: 'flex-end' }}>
                <label
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    gap: '8px',
                    background: isFinancialDisabledByOrder
                      ? 'hsl(var(--bg-main))'
                      : 'hsl(var(--brand)/0.05)',
                    padding: '0 16px',
                    height: '48px',
                    borderRadius: '14px',
                    border: isFinancialDisabledByOrder
                      ? '1px dashed hsl(var(--border))'
                      : '1px dashed hsl(var(--brand)/0.3)',
                    cursor: isFinancialDisabledByOrder ? 'not-allowed' : 'pointer',
                    transition: 'all 0.2s',
                    opacity: isFinancialDisabledByOrder ? 0.6 : 1,
                  }}
                >
                  <input
                    type="checkbox"
                    checked={formData.generate_financial}
                    onChange={handleGenerateFinancialChange}
                    style={{
                      width: '18px',
                      height: '18px',
                      cursor: isFinancialDisabledByOrder ? 'not-allowed' : 'pointer',
                      accentColor: 'hsl(var(--brand))',
                      flexShrink: 0,
                    }}
                    disabled={isFinancialDisabledByOrder}
                  />
                  <span
                    style={{
                      fontWeight: '700',
                      color: isFinancialDisabledByOrder
                        ? 'hsl(var(--text-muted))'
                        : 'hsl(var(--brand))',
                      fontSize: '11px',
                      lineHeight: 1.2,
                    }}
                  >
                    Gerar Financeiro {isFinancialDisabledByOrder && '(Gerado no Pedido)'}
                  </span>
                </label>
              </div>

              {!formData.generate_financial && !isFinancialDisabledByOrder && !isEdit && (
                <div className="tauze-field-group">
                  <label className="tauze-label" htmlFor="motivo-sem-titulo">
                    Motivo de não gerar título *
                  </label>
                  <input
                    id="motivo-sem-titulo"
                    className="tauze-input"
                    placeholder="Ex.: já paga em dinheiro, adiantamento..."
                    value={motivoSemTitulo}
                    onChange={(e) => setMotivoSemTitulo(e.target.value)}
                  />
                </div>
              )}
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
                    Faturas (Espelho do XML)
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
                            color: 'hsl(var(--brand))',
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
                          <CampoMoeda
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
                    const targetComparisonValue =
                      (isServiceInvoice ? valorLiquido : parseFloat(formData.total_value) || 0) -
                      funruralValor;
                    const isMatch =
                      installmentsList.reduce((acc, i) => acc + i.value, 0).toFixed(2) ===
                      targetComparisonValue.toFixed(2);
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
                          (Divergente do valor {isServiceInvoice ? 'líquido' : 'total'} da nota)
                        </span>
                      </div>
                    );
                  })()}
                </div>
              </div>
            )}
          </section>
        )}

        <section className="tauze-form-section">
          <div className="tauze-section-header">
            <h4 className="tauze-section-title" style={{ fontSize: '13px' }}>
              Observações do Recebimento
            </h4>
          </div>
          <div className="tauze-input-grid grid-col-1">
            <div className="tauze-field-group">
              <textarea
                className="tauze-input tauze-textarea"
                placeholder="Notas adicionais sobre a conferência..."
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
