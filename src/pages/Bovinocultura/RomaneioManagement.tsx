import { decimal } from '../../utils/format';
import { concordar, quantos } from '../../lib/concordar';
import React, { useState, useMemo, useRef, useEffect } from 'react';
import { useSearchParams } from 'react-router-dom';
import { toast } from 'react-hot-toast';
import {
  Plus,
  Search,
  Filter,
  Eye,
  FileText,
  Truck,
  TrendingUp,
  Activity,
  Calendar,
  CheckCircle2,
  XCircle,
  Navigation,
  Flag,
  Pencil,
  HandCoins,
  Undo2,
} from 'lucide-react';
import { AnimatePresence } from 'framer-motion';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { supabase } from '../../lib/supabase';

import { useFarmFilter } from '../../hooks/useFarmFilter';
import { SeletorDeCriacao } from './components/SeletorDeCriacao';
import { usePersistentState } from '../../hooks/usePersistentState';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { usePermissions } from '../../hooks/usePermissions';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { KPISkeleton } from '../../components/Feedback/Skeleton';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { RomaneioEmbarqueModal } from '../../components/Modals/RomaneioEmbarqueModal';
import { RomaneioFilterModal } from './components/RomaneioFilterModal';
import { RomaneioDetailsModal } from './components/RomaneioDetailsModal';
import { RomaneioCancelModal } from './components/RomaneioCancelModal';
import { RomaneioChegadaModal, type DadosChegada } from './components/RomaneioChegadaModal';
import { RomaneioAcertoModal, type DadosAcerto } from './components/RomaneioAcertoModal';
import { RendimentoAbateModal } from './components/RendimentoAbateModal';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { fetchAllRows } from '../../utils/supabasePaging';
import { useConfirm } from '../../contexts/ConfirmContext';
import { formatarReais, numeroOuNulo, type ResultadoLote } from '../../utils/resultadoLote';
import {
  calcularKpisRomaneios,
  formatarDataBR,
  normalizarComposicao,
  TIPO_DESTINO_LABEL,
  valorDoRomaneio,
} from '../../utils/romaneio';

const getStatusColor = (status: string) => {
  if (status === 'Pendente') {
    return { bg: 'hsl(38 92% 50% / 0.1)', text: 'hsl(38 92% 50%)' };
  }
  if (status === 'Em Trânsito') {
    return { bg: 'hsl(217 91% 60% / 0.1)', text: 'hsl(217 91% 60%)' };
  }
  if (status === 'Concluído') {
    return { bg: 'hsl(142 71% 45% / 0.1)', text: 'hsl(142 71% 45%)' };
  }
  if (status === 'Cancelado') {
    return { bg: 'hsl(348 83% 47% / 0.1)', text: 'hsl(348 83% 47%)' };
  }
  return { bg: 'hsl(var(--text-muted) / 0.1)', text: 'hsl(var(--text-muted))' };
};

export default function RomaneioManagement() {
  const { confirm } = useConfirm();
  const { can } = usePermissions();
  const {
    activeFarm,
    activeFarmId,
    activeTenantId,
    applyFarmFilter,
    isGlobalMode,
    farms,
    especieId,
  } = useFarmFilter();
  // ROM-11: no modo "todas as fazendas" a lista é consolidada, com a coluna Fazenda.
  const nomeDaFazenda = (id: string | null | undefined): string =>
    String((farms as Array<{ id: string; name?: string }>).find((f) => f.id === id)?.name || '-');
  const [rendimentoAberto, setRendimentoAberto] = useState(false);
  const queryClient = useQueryClient();

  const [searchTerm, setSearchTerm] = usePersistentState('RomaneioManagement_searchTerm', '');
  const [isModalOpen, setIsModalOpen] = useState(false);
  // ?lote=<id> (vindo do check-out do confinamento): abre o embarque com o lote pré-selecionado.
  const [searchParams, setSearchParams] = useSearchParams();
  const preselectLoteId = searchParams.get('lote');
  const podeEmbarcar = can('bovinocultura_romaneios', 'write');
  useEffect(() => {
    if (preselectLoteId && podeEmbarcar) {
      // eslint-disable-next-line react-hooks/set-state-in-effect
      setIsModalOpen(true);
    }
  }, [preselectLoteId, podeEmbarcar]);
  const [editingRomaneio, setEditingRomaneio] = useState<any>(null);
  const [activeTab, setActiveTab] = usePersistentState<
    'TODOS' | 'Concluído' | 'Em Trânsito' | 'Pendente'
  >('RomaneioManagement_activeTab', 'TODOS');
  // 'Rascunho' não existe no banco (CHECK de status); descarta aba salva por versões antigas.
  React.useEffect(() => {
    if ((activeTab as string) === 'Rascunho') {
      setActiveTab('TODOS');
    }
  }, [activeTab, setActiveTab]);

  const [showAdvancedFilters, setShowAdvancedFilters] = usePersistentState(
    'RomaneioManagement_showAdvancedFilters',
    false
  );
  const [filterValues, setFilterValues] = usePersistentState('RomaneioManagement_filterValues', {
    status: 'all',
    dateStart: '',
    dateEnd: '',
    minAnimais: '',
    maxAnimais: '',
    minValor: '',
    maxValor: '',
  });

  const [selectedRomaneio, setSelectedRomaneio] = usePersistentState<any>(
    'RomaneioManagement_selectedRomaneio',
    null
  );
  const [showDetailsModal, setShowDetailsModal] = usePersistentState(
    'RomaneioManagement_showDetailsModal',
    false
  );

  // Fetch romaneios from database
  const { data: romaneiosList = [], isLoading: loading } = useQuery({
    queryKey: [
      'romaneios_list',
      activeFarmId,
      activeTenantId,
      isGlobalMode,
      ...(especieId ? [especieId] : []),
    ],
    queryFn: async () => {
      if (!activeTenantId || (!activeFarmId && !isGlobalMode)) {
        return [];
      }
      // Todas as páginas (o servidor corta em 1.000 linhas); ordem estável para não repetir/pular.
      return await fetchAllRows<any>((from, to) => {
        const lista = applyFarmFilter(supabase.from('romaneios').select('*'));
        // embarque antigo sem espécie gravada aparece em todas as criações
        return (especieId ? lista.or(`especie_id.eq.${especieId},especie_id.is.null`) : lista)
          .order('data', { ascending: false })
          .order('id', { ascending: true })
          .range(from, to);
      });
    },
    enabled: !!activeTenantId && (!!activeFarmId || isGlobalMode),
    staleTime: 10 * 60 * 1000,
    refetchOnWindowFocus: false,
  });

  // Quanto do título do romaneio já foi recebido (FIN-09): selo Recebido / Parcial / Em aberto.
  const { data: recebimentos = {} } = useQuery({
    queryKey: ['romaneio_recebimento', activeTenantId, romaneiosList.length],
    queryFn: async () => {
      const { data, error } = await supabase
        .from('vw_romaneio_recebimento')
        .select('romaneio_id, situacao, total, pago');
      if (error) {
        throw error;
      }
      const mapa: Record<string, { situacao: string; pago: number; total: number }> = {};
      for (const r of data || []) {
        if (r.romaneio_id) {
          mapa[r.romaneio_id] = {
            situacao: String(r.situacao),
            pago: Number(r.pago || 0),
            total: Number(r.total || 0),
          };
        }
      }
      return mapa;
    },
    enabled: !!activeTenantId && romaneiosList.length > 0,
    staleTime: 60 * 1000,
  });

  // Calculate dynamic stats for KPIs
  // Cancelado não conta; "despachados" = já saíram da fazenda; transferência não é faturamento.
  const stats = useMemo(() => calcularKpisRomaneios(romaneiosList), [romaneiosList]);

  const handleShowDetails = (row: any) => {
    setSelectedRomaneio(row);
    setShowDetailsModal(true);
  };

  const handleDownloadPDF = async (row: any) => {
    toast.loading(`Gerando o PDF do Romaneio ${row.codigo || row.id}...`, {
      id: 'pdf-gen',
    });

    try {
      const { data: tenantData } = await supabase
        .from('tenants')
        .select('nome, document')
        .eq('id', activeTenantId)
        .single();

      // ROM-12: relação de animais do embarque (brinco, sexo, categoria, peso), página por página.
      const animaisPdf = await fetchAllRows<any>((from, to) =>
        supabase
          .from('romaneios_animais')
          .select(
            'id, peso_embarque, peso_carcaca_kg, animais(brinco, brinco_eletronico, sexo, categoria, raca)'
          )
          .eq('romaneio_id', row.id)
          .order('id')
          .range(from, to)
      ).catch(() => [] as any[]);

      // jsPDF só é baixado quando o usuário gera o PDF
      const [{ jsPDF }, { default: autoTable }] = await Promise.all([
        import('jspdf'),
        import('jspdf-autotable'),
      ]);
      const doc = new jsPDF({
        orientation: 'portrait',
        unit: 'mm',
        format: 'a4',
      });

      // ─── CABEÇALHO DO DOCUMENTO ─────────────────────────────────────────
      doc.setFillColor(16, 185, 129); // #10b981
      doc.rect(0, 0, 210, 8, 'F');

      // Emitente é o produtor (nome e documento do cliente), não o nome do software.
      doc.setFont('helvetica', 'bold');
      doc.setFontSize(15);
      doc.setTextColor(15, 23, 42); // Navy
      doc.text(String(tenantData?.nome || activeFarm?.name || 'Produtor'), 14, 24, {
        maxWidth: 100,
      });

      doc.setFont('helvetica', 'normal');
      doc.setFontSize(8);
      doc.setTextColor(100, 116, 139);
      doc.text(`Fazenda: ${activeFarm?.name || '-'}`, 14, 29);
      const docCnpj = tenantData?.document || 'Não informado';
      const docIe = (activeFarm as any)?.ie_produtor || 'Não informado';
      doc.text(`CPF/CNPJ: ${docCnpj} | Inscrição Estadual: ${docIe}`, 14, 33);

      // Caixa de Metadados do Romaneio (Lado Direito)
      doc.setDrawColor(226, 232, 240);
      doc.setFillColor(248, 250, 252);
      doc.roundedRect(120, 15, 76, 20, 3, 3, 'FD');

      doc.setFont('helvetica', 'bold');
      doc.setFontSize(10);
      doc.setTextColor(15, 23, 42);
      doc.text(`ROMANEIO Nº ${row.codigo || row.id}`, 125, 21);
      doc.setFont('helvetica', 'normal');
      doc.setFontSize(8);
      doc.text(`Data: ${formatarDataBR(row.data)}`, 125, 26);
      doc.text(`Status: ${row.status.toUpperCase()}`, 125, 31);

      // Linha divisória
      doc.setDrawColor(226, 232, 240);
      doc.line(14, 38, 196, 38);

      // TÍTULO CENTRAL DO DOCUMENTO
      doc.setFont('helvetica', 'bold');
      doc.setFontSize(13);
      doc.setTextColor(15, 23, 42);
      doc.text('ROMANEIO DE EMBARQUE DE ANIMAIS', 14, 46);

      // ─── DADOS DO EMITENTE E DESTINATÁRIO (COMPRADOR) ────────────────────
      doc.setFontSize(10);
      doc.setTextColor(16, 185, 129);
      doc.text('1. DADOS DOS ENVOLVIDOS', 14, 55);
      doc.line(14, 57, 196, 57);

      doc.setFontSize(9);
      doc.setTextColor(100, 116, 139);
      doc.text('Fazenda Origem:', 14, 63);
      doc.setFont('helvetica', 'bold');
      doc.setTextColor(15, 23, 42);
      doc.text(activeFarm?.name || '-', 42, 63);

      doc.setFont('helvetica', 'normal');
      doc.setTextColor(100, 116, 139);
      doc.text('Comprador:', 14, 68);
      doc.setFont('helvetica', 'bold');
      doc.setTextColor(15, 23, 42);
      doc.text(row.comprador, 42, 68);

      doc.setFont('helvetica', 'normal');
      doc.setTextColor(100, 116, 139);
      doc.text('Local de Destino:', 14, 73);
      doc.setFont('helvetica', 'bold');
      doc.setTextColor(15, 23, 42);
      doc.text(row.destino, 42, 73);

      // ─── DADOS DE TRANSPORTE ─────────────────────────────────────────────
      doc.setFontSize(10);
      doc.setTextColor(16, 185, 129);
      doc.text('2. INFORMAÇÕES DE TRANSPORTE', 14, 83);
      doc.line(14, 85, 196, 85);

      doc.setFontSize(9);
      doc.setFont('helvetica', 'normal');
      doc.setTextColor(100, 116, 139);
      doc.text('Motorista:', 14, 91);
      doc.setFont('helvetica', 'bold');
      doc.setTextColor(15, 23, 42);
      doc.text(row.motorista || '-', 35, 91);

      doc.setFont('helvetica', 'normal');
      doc.setTextColor(100, 116, 139);
      doc.text('Placa Veículo:', 110, 91);
      doc.setFont('helvetica', 'bold');
      doc.setTextColor(15, 23, 42);
      doc.text(row.placa || '-', 135, 91);

      doc.setFont('helvetica', 'normal');
      doc.setTextColor(100, 116, 139);
      doc.text('GTA / NF-e:', 14, 96);
      doc.setFont('helvetica', 'bold');
      doc.setTextColor(15, 23, 42);
      const gtaTxt = row.gta_numero
        ? `GTA ${row.gta_numero}${row.gta_serie ? `/${row.gta_serie}` : ''}`
        : '';
      const nfeTxt = row.nfe ? `NF-e ${row.nfe}` : '';
      doc.text([gtaTxt, nfeTxt].filter(Boolean).join('  |  ') || '-', 35, 96);

      // ─── COMPOSIÇÃO DA CARGA (TABELA) ────────────────────────────────────
      doc.setFontSize(10);
      doc.setTextColor(16, 185, 129);
      doc.text('3. COMPOSIÇÃO E DADOS DA CARGA', 14, 106);

      let tableBody: any[] = [];
      const composicao = normalizarComposicao(row.composicao_carga);
      if (composicao.length > 0) {
        tableBody = composicao.map((item) => [
          item.categoria,
          item.raca,
          `${item.qtd} cbç`,
          `${decimal(item.peso_medio, 1)} kg`,
          '—',
          '—',
        ]);
      } else {
        tableBody = [
          [
            'Misto / Não Especificado',
            'Diversas',
            `${row.animais_qtd} cbç`,
            '—',
            `R$ ${(row.valor_estimado / (row.animais_qtd || 1)).toLocaleString('pt-BR', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`,
            `R$ ${Number(row.valor_estimado).toLocaleString('pt-BR', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`,
          ],
        ];
      }

      autoTable(doc, {
        head: [
          [
            'Lote/Categoria',
            'Raça',
            'Qtd de Animais',
            'Peso Médio Est.',
            'Valor Est. Unitário',
            'Valor Total Lote',
          ],
        ],
        body: tableBody,
        startY: 110,
        theme: 'striped',
        headStyles: {
          fillColor: [15, 23, 42],
          textColor: [255, 255, 255],
          fontSize: 9,
          fontStyle: 'bold',
          halign: 'left',
        },
        styles: {
          fontSize: 8.5,
          cellPadding: 4,
        },
        columnStyles: {
          2: { halign: 'center' },
          3: { halign: 'center' },
          4: { halign: 'right' },
          5: { halign: 'right' },
        },
      });

      // Totais Gerais
      const finalY = (doc as any).lastAutoTable.finalY + 8;
      doc.setFillColor(248, 250, 252);
      doc.rect(14, finalY, 182, 12, 'F');
      doc.setFont('helvetica', 'bold');
      doc.setFontSize(9);
      doc.setTextColor(15, 23, 42);
      doc.text('RESUMO GERAL:', 18, finalY + 8);
      doc.text(`TOTAL ANIMAIS: ${row.animais_qtd} cbç`, 70, finalY + 8);
      doc.text(
        `VALOR TOTAL ESTIMADO: R$ ${Number(row.valor_estimado).toLocaleString('pt-BR', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`,
        120,
        finalY + 8
      );

      let fimY = finalY;

      // ─── RELAÇÃO DE ANIMAIS (o que o frigorífico/comprador confere) ───────
      if (animaisPdf.length > 0) {
        const pesoTotalKg = animaisPdf.reduce(
          (s: number, a: any) => s + Number(a.peso_embarque || 0),
          0
        );
        doc.setFont('helvetica', 'bold');
        doc.setFontSize(10);
        doc.setTextColor(16, 185, 129);
        doc.text('4. RELAÇÃO DE ANIMAIS', 14, finalY + 20);
        autoTable(doc, {
          head: [['#', 'Brinco', 'Brinco eletrônico', 'Sexo', 'Categoria', 'Raça', 'Peso (kg)']],
          body: animaisPdf.map((a: any, i: number) => [
            i + 1,
            a.animais?.brinco || '-',
            a.animais?.brinco_eletronico || '-',
            a.animais?.sexo || '-',
            a.animais?.categoria || '-',
            a.animais?.raca || '-',
            a.peso_embarque != null ? decimal(a.peso_embarque, 1) : '-',
          ]),
          foot: [
            [
              '',
              quantos(animaisPdf.length, 'cabeça', 'cabeças'),
              '',
              '',
              '',
              'Total',
              `${pesoTotalKg.toLocaleString('pt-BR', { minimumFractionDigits: 1, maximumFractionDigits: 1 })} kg`,
            ],
          ],
          startY: finalY + 23,
          theme: 'striped',
          headStyles: { fillColor: [15, 23, 42], textColor: [255, 255, 255], fontSize: 8 },
          footStyles: { fillColor: [226, 232, 240], textColor: [15, 23, 42], fontSize: 8 },
          styles: { fontSize: 7.5, cellPadding: 1.8 },
          columnStyles: { 0: { halign: 'right' }, 6: { halign: 'right' } },
        });
        fimY = (doc as any).lastAutoTable.finalY - 8;
      }

      // ─── CHEGADA E ACERTO (quando já houve) ──────────────────────────────
      if (row.peso_chegada_kg || row.valor_liquido) {
        const nf = (v: unknown, d = 2) =>
          Number(v || 0).toLocaleString('pt-BR', {
            minimumFractionDigits: d,
            maximumFractionDigits: d,
          });
        const linhas: string[][] = [];
        if (row.peso_chegada_kg) {
          linhas.push(['Peso de chegada', `${nf(row.peso_chegada_kg, 1)} kg`]);
        }
        if (row.mortos_qtd) {
          linhas.push(['Mortos no transporte', `${row.mortos_qtd} cbç`]);
        }
        if (row.peso_carcaca_kg) {
          linhas.push(['Peso de carcaça', `${nf(row.peso_carcaca_kg, 1)} kg`]);
        }
        if (row.rendimento_real_pct) {
          linhas.push(['Rendimento de carcaça', `${nf(row.rendimento_real_pct, 1)} %`]);
        }
        if (row.valor_bruto) {
          linhas.push(['Valor bruto', `R$ ${nf(row.valor_bruto)}`]);
        }
        if (row.valor_liquido) {
          linhas.push(['Valor líquido', `R$ ${nf(row.valor_liquido)}`]);
        }
        if (linhas.length > 0) {
          autoTable(doc, {
            head: [['Chegada e acerto', '']],
            body: linhas,
            startY: fimY + 12,
            theme: 'plain',
            headStyles: { fontStyle: 'bold', textColor: [16, 185, 129], fontSize: 10 },
            styles: { fontSize: 8.5, cellPadding: 1.5 },
            columnStyles: { 1: { halign: 'right' } },
          });
          fimY = (doc as any).lastAutoTable.finalY - 8;
        }
      }

      // ─── VENDA DE ANIMAL VIVO EM CARÊNCIA DE ABATE (D-05) ────────────────
      const carVenda: any[] = Array.isArray(row.carencia_venda) ? row.carencia_venda : [];
      // fimY aponta 8 mm acima do fim da última tabela; sem tabelas novas, finalY já é o ponto de partida.
      const baseY = fimY === finalY ? finalY : fimY + 16;
      if (carVenda.length > 0) {
        doc.setFont('helvetica', 'bold');
        doc.setFontSize(9);
        doc.setTextColor(180, 83, 9);
        doc.text(
          'ANIMAIS EM CARÊNCIA DE ABATE — venda de animal vivo (o comprador foi informado)',
          14,
          baseY + 20
        );
        autoTable(doc, {
          head: [['Brinco', 'Manejo sanitário', 'Em carência até']],
          body: carVenda.map((c) => [`#${c.brinco}`, c.manejo || '—', formatarDataBR(c.liberacao)]),
          startY: baseY + 23,
          theme: 'striped',
          headStyles: { fillColor: [180, 83, 9], textColor: [255, 255, 255], fontSize: 8 },
          styles: { fontSize: 8, cellPadding: 2 },
        });
        fimY = (doc as any).lastAutoTable.finalY - 8;
      }

      // ─── ASSINATURAS E RESPONSABILIDADES ─────────────────────────────────
      let signatureY = fimY + 35;
      // Tabela de carência longa empurra as assinaturas para fora da folha: vai para uma nova página.
      if (signatureY > (doc as any).internal.pageSize.getHeight() - 25) {
        doc.addPage();
        signatureY = 30;
      }
      doc.line(14, signatureY, 64, signatureY);
      doc.setFont('helvetica', 'normal');
      doc.setFontSize(8);
      doc.setTextColor(100, 116, 139);
      doc.text('Responsável Fazenda (Emitente)', 14, signatureY + 4);

      doc.line(80, signatureY, 130, signatureY);
      doc.text('Motorista (Transportador)', 80, signatureY + 4);

      doc.line(146, signatureY, 196, signatureY);
      doc.text('Recebedor (Comprador)', 146, signatureY + 4);

      // Rodapé com numeração
      const pageCount = (doc as any).internal.getNumberOfPages();
      for (let i = 1; i <= pageCount; i++) {
        doc.setPage(i);
        doc.setFontSize(8);
        doc.setTextColor(148, 163, 184);
        doc.text(
          `Documento eletrônico gerado pelo Tauze ERP - Página ${i} de ${pageCount}`,
          doc.internal.pageSize.getWidth() / 2,
          doc.internal.pageSize.getHeight() - 10,
          { align: 'center' }
        );
      }

      doc.save(`romaneio_${row.codigo || row.id}.pdf`);
      toast.success(`PDF do Romaneio ${row.codigo || row.id} baixado com sucesso!`, {
        id: 'pdf-gen',
      });
    } catch (err: any) {
      console.error(err);
      toast.error(`Erro ao gerar documento PDF: ${err.message}`, { id: 'pdf-gen' });
    }
  };

  // ── Status Transitions ───────────────────────────────────────────────────
  const transitMutation = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase.rpc('transit_romaneio', {
        p_id: id,
        p_tenant_id: activeTenantId,
      });
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['romaneios_list'] });
      queryClient.invalidateQueries({ queryKey: ['romaneio_historico'] });
      queryClient.invalidateQueries({ queryKey: ['animais'] });
      toast.success('Romaneio confirmado: os animais estão em trânsito.');
    },
    onError: (err: any) => toast.error(`Erro: ${err.message}`),
  });

  const [concludeTarget, setConcludeTarget] = useState<any | null>(null);

  // PCT-15 (VIVO-10/REB-18): venda ou abate que zera o lote oferece "Encerrar lote" e mostra o resultado.
  const oferecerEncerrarLotes = async (romaneioId: string) => {
    if (!can('bovinocultura_lotes', 'write') || !can('financeiro', 'read')) {
      return;
    }
    try {
      const { data: zerados, error } = await supabase.rpc('romaneio_lotes_zerados', {
        p_romaneio: romaneioId,
      });
      if (error || !zerados?.length) {
        return;
      }
      for (const lote of zerados as { lote_id: string; lote_nome: string }[]) {
        const ok = await confirm({
          title: 'Encerrar lote',
          description: `O lote "${lote.lote_nome}" ficou sem animais. Encerrar agora? O resultado (custo da @ produzida, custo por cabeça/dia e margem) é calculado e guardado.`,
          confirmText: 'Encerrar lote',
          cancelText: 'Depois',
          variant: 'primary',
        });
        if (!ok) {
          continue;
        }
        const { data: res, error: errFinal } = await supabase.rpc('lote_finalizar', {
          p_lote_id: lote.lote_id,
        });
        if (errFinal) {
          toast.error(`Não foi possível encerrar o lote: ${errFinal.message}`);
          continue;
        }
        const r = res as unknown as ResultadoLote;
        const margem = numeroOuNulo(r?.margem);
        toast.success(
          margem !== null
            ? `Lote "${lote.lote_nome}" encerrado. Margem: ${formatarReais(margem)}${
                numeroOuNulo(r?.custo_arroba_produzida) !== null
                  ? ` · custo da @ produzida ${formatarReais(r?.custo_arroba_produzida)}`
                  : ''
              }.`
            : `Lote "${lote.lote_nome}" encerrado.`,
          { duration: 8000 }
        );
        queryClient.invalidateQueries({ queryKey: ['report'] });
        queryClient.invalidateQueries({ queryKey: ['resultado-lote'] });
        queryClient.invalidateQueries({ queryKey: ['resultado-lotes'] });
      }
    } catch {
      // oferta opcional: falha silenciosa; o botão "Encerrar lote" segue no detalhe do lote
    }
  };

  const concludeMutation = useMutation({
    mutationFn: async ({ row, chegada }: { row: any; chegada: DadosChegada }) => {
      const { error } = await supabase.rpc('conclude_romaneio', {
        p_id: row.id,
        p_tipo_destino: row.tipo_destino,
        p_tenant_id: activeTenantId,
        p_chegada: chegada,
      });
      if (error) {
        throw error;
      }
      return { row, chegada };
    },
    onSuccess: ({ row, chegada }) => {
      setConcludeTarget(null);
      queryClient.invalidateQueries({ queryKey: ['romaneios_list'] });
      queryClient.invalidateQueries({ queryKey: ['romaneio_historico'] });
      queryClient.invalidateQueries({ queryKey: ['animais'] });
      const finais: Record<string, string> = {
        ABATE: 'Abatidos',
        VENDA: 'Vendidos',
        TRANSFERENCIA: 'Transferidos',
      };
      // Transferência para fazenda própria: os animais chegam ativos na fazenda de destino.
      const textoFinal =
        row.tipo_destino === 'TRANSFERENCIA' && row.fazenda_destino_id
          ? 'ativos na fazenda de destino'
          : `registrados como ${finais[row.tipo_destino] || 'concluídos'}`;
      const mortos = chegada.animais_mortos.length;
      toast.success(
        `Romaneio concluído! Animais ${textoFinal}${
          mortos > 0 ? ` (${mortos} morto${mortos > 1 ? 's' : ''} no transporte)` : ''
        }.`
      );
      void oferecerEncerrarLotes(row.id);
    },
    onError: (err: any) => toast.error(`Erro: ${err.message}`),
  });

  const handleConfirmTransit = async (row: any) => {
    const ok = await confirm({
      title: 'Confirmar Em Trânsito',
      description: `Confirma que o Romaneio ${row.codigo || row.id} saiu da fazenda? Os animais passam para “em trânsito”.`,
      confirmText: 'Confirmar Saída',
      cancelText: 'Cancelar',
      variant: 'primary',
    });
    if (ok) {
      transitMutation.mutate(row.id);
    }
  };

  const handleConclude = async (row: any) => {
    // O destino que vale é o gravado no embarque. Romaneio antigo sem destino precisa
    // ser editado antes (o banco também recusa, para não concluir como "Abatido" por omissão).
    if (!row.tipo_destino) {
      toast.error(
        'Este romaneio é anterior ao campo "Tipo de destino". Clique em Editar, informe o destino e depois conclua.'
      );
      return;
    }
    // Abre o modal de chegada (data, peso, mortes no transporte); a conclusão roda ao confirmar lá.
    setConcludeTarget(row);
  };

  // Acerto da venda/abate: o que o comprador de fato pagou (romaneio já Concluído).
  const [acertoTarget, setAcertoTarget] = useState<any | null>(null);

  const acertoMutation = useMutation({
    mutationFn: async ({ row, acerto }: { row: any; acerto: DadosAcerto }) => {
      const { comissao, ...acertoSemComissao } = acerto;
      const { data, error } = await supabase.rpc('registrar_acerto_romaneio', {
        p_id: row.id,
        p_tenant_id: activeTenantId,
        p_acerto: acertoSemComissao,
      });
      if (error) {
        throw error;
      }
      // FIN-03: a regra de comissão vale também ao refazer o acerto (sem corretor, limpa a comissão antiga).
      if (comissao || row.comissionado_id) {
        const { error: errCom } = await supabase.rpc('definir_comissao_romaneio', {
          p_tenant_id: activeTenantId,
          p_romaneio_id: row.id,
          p_comissionado_id: comissao?.comissionado_id ?? null,
          p_percentual: comissao?.percentual ?? null,
          p_base: comissao?.base ?? 'LIQUIDO',
          p_modo: comissao?.modo ?? 'PROPORCIONAL',
        });
        if (errCom) {
          throw new Error(`Acerto gravado, mas a comissão não: ${errCom.message}`);
        }
      }
      return data as { valor_liquido?: number; nota_diferenca?: number | null } | null;
    },
    onSuccess: (data) => {
      setAcertoTarget(null);
      queryClient.invalidateQueries({ queryKey: ['romaneios_list'] });
      queryClient.invalidateQueries({ queryKey: ['animais'] });
      queryClient.invalidateQueries({ queryKey: ['contas_receber'] });
      queryClient.invalidateQueries({ queryKey: ['contas_pagar'] });
      const liquido = Number(data?.valor_liquido || 0);
      toast.success(
        `Acerto gravado${
          liquido > 0
            ? `: ${liquido.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })} a receber`
            : ''
        }. Conta a receber e valor de venda dos animais atualizados.`
      );
      // ROM-05: a nota saiu no embarque pelo valor estimado
      const dif = Number(data?.nota_diferenca || 0);
      if (dif !== 0) {
        const valor = Math.abs(dif).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });
        toast(
          dif < 0
            ? `A nota emitida no embarque ficou ${valor} abaixo do acerto. Emita o complemento em Vendas, Notas Fiscais de Saída.`
            : `A nota emitida no embarque ficou ${valor} acima do acerto. Combine com o contador o ajuste do documento.`,
          { icon: '⚠️', duration: 10000 }
        );
      }
    },
    onError: (err: any) => toast.error(err.message || 'Não foi possível gravar o acerto.'),
  });

  const [cancelTarget, setCancelTarget] = useState<any | null>(null);

  const cancelMutation = useMutation({
    mutationFn: async ({ id, motivo }: { id: string; motivo: string }) => {
      const { error } = await supabase.rpc('cancel_romaneio', {
        p_id: id,
        p_tenant_id: activeTenantId,
        p_motivo: motivo,
      });
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      setCancelTarget(null);
      queryClient.invalidateQueries({ queryKey: ['romaneios_list'] });
      queryClient.invalidateQueries({ queryKey: ['romaneio_historico'] });
      // Os animais voltam a ATIVO: a lista de disponíveis para embarque precisa recarregar.
      queryClient.invalidateQueries({ queryKey: ['animais_embarque'] });
      queryClient.invalidateQueries({ queryKey: ['animais'] });
      toast.success('Romaneio cancelado com sucesso — animais liberados para novo embarque.');
    },
    onError: (err: any) => {
      toast.error(`Erro ao cancelar romaneio: ${err.message}`);
    },
  });

  // Estorno da conclusão (INT-11): venda concluída por engano volta para "Em trânsito".
  const [estornoTarget, setEstornoTarget] = useState<any | null>(null);

  const estornoMutation = useMutation({
    mutationFn: async ({ id, motivo }: { id: string; motivo: string }) => {
      const { data, error } = await supabase.rpc('estornar_conclusao_romaneio', {
        p_id: id,
        p_tenant_id: activeTenantId,
        p_motivo: motivo,
      });
      if (error) {
        throw error;
      }
      return data as {
        animais?: number;
        sem_lote?: number;
        titulo_removido?: boolean;
        frete_vinculado?: string | null;
        anexos?: string[];
      } | null;
    },
    onSuccess: async (res) => {
      setEstornoTarget(null);
      // As linhas dos anexos do título já saíram no banco; o arquivo no Storage sai aqui.
      if (res?.anexos?.length) {
        const { error: eStorage } = await supabase.storage
          .from('financeiro-anexos')
          .remove(res.anexos);
        if (eStorage) {
          console.error('[Romaneio] Arquivos do título não removidos do Storage:', eStorage);
        }
      }
      queryClient.invalidateQueries({ queryKey: ['romaneios_list'] });
      queryClient.invalidateQueries({ queryKey: ['romaneio_historico'] });
      queryClient.invalidateQueries({ queryKey: ['animais_embarque'] });
      queryClient.invalidateQueries({ queryKey: ['animais'] });
      queryClient.invalidateQueries({ queryKey: ['contas_receber'] });
      const avisos = [
        'Os animais voltaram para "Em trânsito"; realoque os pastos ao concluir de novo ou ao cancelar.',
        res?.sem_lote
          ? concordar(
              `${res.sem_lote} animal(is) ficaram sem lote (o lote de origem não existe mais).`
            )
          : '',
        res?.frete_vinculado
          ? `Há frete ligado a este romaneio (${res.frete_vinculado}): confira na Frota, ele não foi alterado.`
          : '',
      ].filter(Boolean);
      toast.success(`Conclusão estornada. ${avisos.join(' ')}`, { duration: 9000 });
    },
    onError: (err: any) => toast.error(`Não foi possível estornar: ${err.message}`),
  });

  const handleCancelRomaneio = async (row: any) => {
    if (row.status === 'Cancelado') {
      toast.error('Este romaneio já está cancelado.');
      return;
    }
    if (row.status === 'Concluído') {
      toast.error(
        'Romaneio concluído: use "Estornar conclusão" (desfaz a venda) e depois cancele.'
      );
      return;
    }
    // Abre o modal que exige o motivo; o cancelamento só roda ao confirmar lá.
    setCancelTarget(row);
  };

  // Estado próprio da edição: o `selectedRomaneio` (detalhes) fica salvo no navegador e
  // reabriria "Novo embarque" como edição do último romaneio visto.
  const handleOpenEdit = (row: any) => {
    setEditingRomaneio(row);
    setIsModalOpen(true);
  };

  const columns = [
    ...(isGlobalMode
      ? [
          {
            header: 'Fazenda',
            accessor: (row: any) => <span>{nomeDaFazenda(row.fazenda_id)}</span>,
          },
        ]
      : []),
    {
      header: 'Romaneio',
      accessor: (row: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px' }}>
          <strong style={{ color: 'hsl(var(--text-main))' }}>
            {row.codigo || row.id.split('-')[0]}
          </strong>
          <span className="sub-meta">{formatarDataBR(row.data)}</span>
        </div>
      ),
    },
    {
      header: 'Comprador / Destino',
      accessor: (row: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px' }}>
          <span style={{ fontWeight: 600 }}>{row.comprador}</span>
          <span className="sub-meta">{row.destino || '-'}</span>
        </div>
      ),
    },
    {
      header: 'Transporte',
      accessor: (row: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px' }}>
          <span style={{ fontWeight: 600 }}>{row.placa || '-'}</span>
          <span className="sub-meta">{row.motorista || '-'}</span>
        </div>
      ),
    },
    {
      header: 'Volume / Valor',
      accessor: (row: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px' }}>
          <div
            style={{
              display: 'inline-flex',
              padding: '2px 6px',
              background: 'hsl(var(--brand)/0.1)',
              color: 'hsl(var(--brand))',
              borderRadius: '8px',
              fontSize: '11px',
              fontWeight: 800,
              width: 'fit-content',
            }}
          >
            {row.animais_qtd} cbç
          </div>
          <span style={{ fontWeight: 700, color: 'hsl(142 71% 45%)', fontSize: '12px' }}>
            {new Intl.NumberFormat('pt-BR', { style: 'currency', currency: 'BRL' }).format(
              valorDoRomaneio(row)
            )}
          </span>
          {/* Sem acerto, o valor é só a estimativa do embarque. */}
          {row.status === 'Concluído' && row.tipo_destino !== 'TRANSFERENCIA' && (
            <span className="sub-meta" style={{ fontSize: '10px' }}>
              {row.acerto_data ? 'acertado' : 'estimado · sem acerto'}
            </span>
          )}
          {recebimentos[row.id] && (
            <span
              className="sub-meta"
              style={{ fontSize: '10px', fontWeight: 700 }}
              title={`Recebido ${recebimentos[row.id].pago.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })} de ${recebimentos[row.id].total.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })}`}
            >
              {recebimentos[row.id].situacao === 'RECEBIDO'
                ? 'Recebido'
                : recebimentos[row.id].situacao === 'PARCIAL'
                  ? 'Recebido em parte'
                  : 'A receber'}
            </span>
          )}
        </div>
      ),
    },
    {
      header: 'Status',
      accessor: (row: any) => {
        const colors = getStatusColor(row.status);
        return (
          <div
            style={{
              display: 'inline-flex',
              alignItems: 'center',
              padding: '4px 10px',
              borderRadius: '12px',
              background: colors.bg,
              color: colors.text,
              fontSize: '12px',
              fontWeight: 800,
              gap: '4px',
            }}
          >
            {row.status === 'Concluído' && <CheckCircle2 size={12} />}
            {row.status === 'Em Trânsito' && <Truck size={12} />}
            {row.status === 'Pendente' && <Activity size={12} />}
            {row.status === 'Cancelado' && <XCircle size={12} />}
            {row.status}
          </div>
        );
      },
    },
    {
      header: 'GTA / NF-e',
      accessor: (row: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px' }}>
          {row.gta_numero && (
            <span className="main-text" style={{ fontSize: '12px', fontWeight: 700 }}>
              GTA: {row.gta_numero}
            </span>
          )}
          {row.nfe && (
            <span className="sub-meta" style={{ fontFamily: 'monospace' }}>
              {row.nfe}
            </span>
          )}
          {!row.gta_numero && !row.nfe && (
            <span style={{ color: 'hsl(var(--text-muted))' }}>—</span>
          )}
        </div>
      ),
    },
    {
      header: 'Ações',
      accessor: (row: any) => (
        <div style={{ display: 'flex', gap: '6px', flexWrap: 'wrap' }}>
          <button
            onClick={() => handleShowDetails(row)}
            className="action-dot info"
            title="Visualizar Detalhes"
          >
            <Eye size={14} />
          </button>
          <button
            onClick={() => handleDownloadPDF(row)}
            className="action-dot"
            title="Baixar PDF"
            style={{ background: 'hsl(var(--brand) / 0.1)', color: 'hsl(var(--brand))' }}
          >
            <FileText size={14} />
          </button>
          {can('bovinocultura_romaneios', 'write') &&
            (row.status === 'Pendente' || row.status === 'Em Trânsito') && (
              <button
                onClick={() => handleOpenEdit(row)}
                className="action-dot edit"
                title="Editar dados do romaneio"
                aria-label="Editar dados do romaneio"
              >
                <Pencil size={14} />
              </button>
            )}
          {can('bovinocultura_romaneios', 'write') && row.status === 'Pendente' && (
            <button
              onClick={() => handleConfirmTransit(row)}
              className="action-dot"
              title="Confirmar Saída / Em Trânsito"
              style={{ background: 'hsl(217 91% 60% / 0.1)', color: 'hsl(217 91% 60%)' }}
            >
              <Navigation size={14} />
            </button>
          )}
          {can('bovinocultura_romaneios', 'write') && row.status === 'Em Trânsito' && (
            <button
              onClick={() => handleConclude(row)}
              className="action-dot"
              title="Confirmar Chegada e Concluir"
              style={{ background: 'hsl(142 71% 45% / 0.1)', color: 'hsl(142 71% 45%)' }}
            >
              <Flag size={14} />
            </button>
          )}
          {can('bovinocultura_romaneios', 'write') &&
            row.status === 'Concluído' &&
            (row.tipo_destino === 'ABATE' || row.tipo_destino === 'VENDA') && (
              <button
                onClick={() => setAcertoTarget(row)}
                className="action-dot"
                title={row.acerto_data ? 'Refazer acerto da venda' : 'Lançar acerto da venda'}
                aria-label={row.acerto_data ? 'Refazer acerto da venda' : 'Lançar acerto da venda'}
                style={{ background: 'hsl(142 71% 45% / 0.1)', color: 'hsl(142 71% 45%)' }}
              >
                <HandCoins size={14} />
              </button>
            )}
          {can('bovinocultura_romaneios', 'delete') && row.status === 'Concluído' && (
            <button
              onClick={() => setEstornoTarget(row)}
              className="action-dot delete"
              title="Estornar conclusão (desfazer a venda)"
              aria-label="Estornar conclusão do romaneio"
            >
              <Undo2 size={14} />
            </button>
          )}
          {can('bovinocultura_romaneios', 'delete') &&
            row.status !== 'Cancelado' &&
            row.status !== 'Concluído' && (
              <button
                onClick={() => handleCancelRomaneio(row)}
                className="action-dot delete"
                title="Cancelar Romaneio"
              >
                <XCircle size={14} />
              </button>
            )}
        </div>
      ),
    },
  ];

  const filteredData = romaneiosList.filter((r) => {
    const termo = searchTerm.trim().toLowerCase();
    const matchesSearch =
      !termo ||
      [r.codigo || r.id, r.comprador, r.destino, r.gta_numero, r.nfe, r.placa, r.motorista].some(
        (v) =>
          String(v ?? '')
            .toLowerCase()
            .includes(termo)
      );
    const matchesTab = activeTab === 'TODOS' || r.status === activeTab;

    // Advanced Filters
    const matchesStatus = filterValues.status === 'all' || r.status === filterValues.status;
    const matchesDate =
      (!filterValues.dateStart || r.data >= filterValues.dateStart) &&
      (!filterValues.dateEnd || r.data <= filterValues.dateEnd);
    const matchesMinAnimais =
      !filterValues.minAnimais || r.animais_qtd >= parseInt(filterValues.minAnimais);
    const matchesMaxAnimais =
      !filterValues.maxAnimais || r.animais_qtd <= parseInt(filterValues.maxAnimais);
    const matchesMinValor =
      !filterValues.minValor || valorDoRomaneio(r) >= parseFloat(filterValues.minValor);
    const matchesMaxValor =
      !filterValues.maxValor || valorDoRomaneio(r) <= parseFloat(filterValues.maxValor);

    return (
      matchesSearch &&
      matchesTab &&
      matchesStatus &&
      matchesDate &&
      matchesMinAnimais &&
      matchesMaxAnimais &&
      matchesMinValor &&
      matchesMaxValor
    );
  });

  // Menu de exportação: fecha ao clicar fora, com Esc ou ao escolher um formato.
  const [exportOpen, setExportOpen] = useState(false);
  const exportRef = useRef<HTMLDivElement>(null);
  useEffect(() => {
    if (!exportOpen) {
      return undefined;
    }
    const aoClicarFora = (e: MouseEvent) => {
      if (exportRef.current && !exportRef.current.contains(e.target as Node)) {
        setExportOpen(false);
      }
    };
    const aoTeclar = (e: KeyboardEvent) => {
      if (e.key === 'Escape') {
        setExportOpen(false);
      }
    };
    document.addEventListener('mousedown', aoClicarFora);
    document.addEventListener('keydown', aoTeclar);
    return () => {
      document.removeEventListener('mousedown', aoClicarFora);
      document.removeEventListener('keydown', aoTeclar);
    };
  }, [exportOpen]);

  // Exportação legível (sem ids internos, tenant_id nem JSON da composição).
  const dadosExport = filteredData.map((r) => ({
    Código: r.codigo || r.id,
    'Data de embarque': formatarDataBR(r.data),
    Comprador: r.comprador,
    'CPF/CNPJ': r.comprador_cnpj || '',
    Destino: r.destino || '',
    'Tipo de destino': TIPO_DESTINO_LABEL[r.tipo_destino] || '',
    Placa: r.placa || '',
    Motorista: r.motorista || '',
    GTA: r.gta_numero || '',
    'Série GTA': r.gta_serie || '',
    'NF-e': r.nfe || '',
    Animais: r.animais_qtd,
    'Valor estimado (R$)': Number(r.valor_estimado || 0),
    Status: r.status,
    'Data de chegada': r.data_chegada ? formatarDataBR(r.data_chegada) : '',
    'Peso na chegada (kg)': r.peso_chegada_kg ? Number(r.peso_chegada_kg) : '',
    'Mortos no transporte': Number(r.mortos_qtd || 0),
  }));

  return (
    <div className="romaneio-mgmt-page animate-slide-up">
      {/* ─── Header ────────────────────────────────────────────────────────── */}
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: 'Rebanho', href: '/rebanho/dashboard' },
              { label: 'Embarques & Romaneios' },
            ]}
          />
          <h1 className="page-title">Embarques & Romaneios</h1>
          <p className="page-subtitle">
            Monitore, crie e emita documentos logísticos para o transporte de animais da{' '}
            {activeFarm?.name || 'sua fazenda'}.
          </p>
        </div>

        <div className="page-actions">
          <button className="secondary-btn" onClick={() => setRendimentoAberto(true)}>
            Rendimento de abate
          </button>
          {can('bovinocultura_romaneios', 'write') && (
            <button
              className="primary-btn"
              disabled={!activeFarmId}
              title={
                activeFarmId
                  ? undefined
                  : 'Escolha uma fazenda para criar o embarque (modo todas as fazendas)'
              }
              onClick={() => {
                setEditingRomaneio(null);
                setIsModalOpen(true);
              }}
            >
              <Plus size={18} />
              Novo embarque
            </button>
          )}
        </div>
      </header>
      <SeletorDeCriacao />

      {/* ─── KPIs ──────────────────────────────────────────────────────────── */}
      <div className="next-gen-kpi-grid">
        {loading ? (
          Array(4)
            .fill(0)
            .map((_, i) => <KPISkeleton key={i} />)
        ) : (
          <>
            <TauzeStatCard
              label="Total de Embarques"
              value={stats.totalCount.toString()}
              subtitle="Exceto cancelados"
              icon={Truck}
              color="#3b82f6"
            />
            <TauzeStatCard
              label="Animais Despachados"
              value={`${stats.totalAnimals} cab.`}
              change="Já saíram da fazenda"
              subtitle="Em trânsito e concluídos"
              icon={Activity}
              color="hsl(var(--brand))"
            />
            <TauzeStatCard
              label="Valor Total Estimado"
              value={new Intl.NumberFormat('pt-BR', {
                style: 'currency',
                currency: 'BRL',
                maximumFractionDigits: 0,
              }).format(stats.totalValue)}
              change="Só abate e venda"
              subtitle="Sem cancelados nem transferências"
              icon={TrendingUp}
              color="#10b981"
            />
            <TauzeStatCard
              label="Embarques Pendentes"
              value={stats.pendentesCount.toString()}
              subtitle="Aguardando liberação / NF-e"
              icon={Calendar}
              color="#f59e0b"
            />
          </>
        )}
      </div>

      {/* ─── Main Content ────────────────────────────────────────────────────── */}
      <div className="tauze-controls-row">
        <div className="tauze-tab-group">
          <button
            className={`tauze-tab-item ${activeTab === 'TODOS' ? 'active' : ''}`}
            onClick={() => setActiveTab('TODOS')}
          >
            Todos Romaneios
          </button>
          <button
            className={`tauze-tab-item ${activeTab === 'Concluído' ? 'active' : ''}`}
            onClick={() => setActiveTab('Concluído')}
          >
            Concluídos
          </button>
          <button
            className={`tauze-tab-item ${activeTab === 'Em Trânsito' ? 'active' : ''}`}
            onClick={() => setActiveTab('Em Trânsito')}
          >
            Em Trânsito
          </button>
          <button
            className={`tauze-tab-item ${activeTab === 'Pendente' ? 'active' : ''}`}
            onClick={() => setActiveTab('Pendente')}
          >
            Pendentes
          </button>
        </div>

        <div className="tauze-search-wrapper">
          <Search size={18} className="s-icon" />
          <input
            type="text"
            className="tauze-search-input"
            placeholder="Buscar por código, comprador, destino, GTA, NF-e, placa ou motorista..."
            value={searchTerm}
            onChange={(e) => setSearchTerm(e.target.value)}
          />
        </div>

        <div className="tauze-filter-group">
          <button
            className={`icon-btn-secondary ${showAdvancedFilters ? 'active' : ''}`}
            title="Filtros Avançados"
            onClick={() => setShowAdvancedFilters(true)}
          >
            <Filter size={20} />
          </button>

          <div className="export-dropdown-container" ref={exportRef}>
            <button
              className="icon-btn-secondary"
              title="Exportar"
              aria-haspopup="menu"
              aria-expanded={exportOpen}
              onClick={() => setExportOpen((v) => !v)}
            >
              <FileText size={20} />
            </button>
            <div id="export-menu-romaneios" className={`export-menu${exportOpen ? ' active' : ''}`}>
              <button
                onClick={() => {
                  exportToCSV(dadosExport, 'romaneios');
                  setExportOpen(false);
                }}
              >
                Excel (.CSV)
              </button>
              <button
                onClick={() => {
                  exportToExcel(dadosExport, 'romaneios');
                  setExportOpen(false);
                }}
              >
                Excel (.xlsx)
              </button>
              <button
                onClick={() => {
                  exportToPDF(
                    filteredData.map((r) => ({
                      Código: r.codigo || r.id,
                      Data: formatarDataBR(r.data),
                      Comprador: r.comprador,
                      Destino: r.destino,
                      Animais: `${r.animais_qtd} cbç`,
                      'Valor Est.': new Intl.NumberFormat('pt-BR', {
                        style: 'currency',
                        currency: 'BRL',
                      }).format(Number(r.valor_estimado || 0)),
                      Status: r.status,
                    })),
                    'romaneios',
                    'Relatório de Embarques & Romaneios'
                  );
                  setExportOpen(false);
                }}
              >
                PDF
              </button>
            </div>
          </div>
        </div>
      </div>

      <div className="management-content">
        <ModernTable
          mobileCards
          columns={columns}
          data={filteredData}
          loading={loading}
          hideHeader={true}
          totalCount={filteredData.length}
          itemsPerPage={12}
          emptyState={
            <EmptyState
              icon={Truck}
              title="Nenhum romaneio encontrado"
              description="Não encontramos resultados para a sua busca ou não há embarques registrados."
              actionLabel={
                can('bovinocultura_romaneios', 'write') ? 'Criar Novo Embarque' : undefined
              }
              onAction={
                can('bovinocultura_romaneios', 'write')
                  ? () => {
                      setEditingRomaneio(null);
                      setIsModalOpen(true);
                    }
                  : undefined
              }
            />
          }
        />
      </div>

      {/* ─── Modals ────────────────────────────────────────────────────────── */}
      <RomaneioEmbarqueModal
        isOpen={isModalOpen}
        initialData={editingRomaneio}
        preselectLoteId={preselectLoteId}
        onClose={() => {
          setIsModalOpen(false);
          setEditingRomaneio(null);
          if (preselectLoteId) {
            setSearchParams({}, { replace: true });
          }
        }}
        onGerarNF={() => {
          // O próprio modal já exibe o toast de sucesso; aqui só fecha e atualiza.
          setIsModalOpen(false);
          setEditingRomaneio(null);
          if (preselectLoteId) {
            setSearchParams({}, { replace: true });
          }
          queryClient.invalidateQueries({ queryKey: ['romaneios_list'] });
        }}
      />

      {concludeTarget && (
        <RomaneioChegadaModal
          romaneio={concludeTarget}
          saving={concludeMutation.isPending}
          onClose={() => setConcludeTarget(null)}
          onConfirm={(chegada) => concludeMutation.mutate({ row: concludeTarget, chegada })}
        />
      )}

      {acertoTarget && (
        <RomaneioAcertoModal
          romaneio={acertoTarget}
          saving={acertoMutation.isPending}
          onClose={() => setAcertoTarget(null)}
          onConfirm={(acerto) => acertoMutation.mutate({ row: acertoTarget, acerto })}
        />
      )}

      <RendimentoAbateModal isOpen={rendimentoAberto} onClose={() => setRendimentoAberto(false)} />

      {cancelTarget && (
        <RomaneioCancelModal
          isOpen
          codigo={cancelTarget.codigo || cancelTarget.id}
          saving={cancelMutation.isPending}
          onClose={() => setCancelTarget(null)}
          onConfirm={(motivo) => cancelMutation.mutate({ id: cancelTarget.id, motivo })}
        />
      )}

      {estornoTarget && (
        <RomaneioCancelModal
          isOpen
          variante="estornar"
          codigo={estornoTarget.codigo || estornoTarget.id}
          saving={estornoMutation.isPending}
          onClose={() => setEstornoTarget(null)}
          onConfirm={(motivo) => estornoMutation.mutate({ id: estornoTarget.id, motivo })}
        />
      )}

      <RomaneioFilterModal
        isOpen={showAdvancedFilters}
        onClose={() => setShowAdvancedFilters(false)}
        filters={filterValues}
        setFilters={setFilterValues}
      />

      <AnimatePresence>
        {showDetailsModal && (
          <RomaneioDetailsModal
            isOpen={showDetailsModal}
            onClose={() => setShowDetailsModal(false)}
            romaneio={selectedRomaneio}
            onDownloadPDF={handleDownloadPDF}
          />
        )}
      </AnimatePresence>
    </div>
  );
}
