import { decimal, quantia } from '../../../utils/format';
import { concordar, quantos } from '../../../lib/concordar';
import React, { useState, useEffect } from 'react';
import { ehProcedimento, tiposDeManejoForm } from '../../../constants/sanidade';
import { buscarProdutosDoCarrinho } from '../../../lib/carrinhoCampo';
import {
  Scale,
  HeartPulse,
  Calendar,
  FileText,
  Hash,
  Stethoscope,
  Activity,
  AlertCircle,
  Sparkles,
} from 'lucide-react';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { CampoNumero } from '../../../components/Form/CampoNumero';
import { comoSeChama, daMesmaEspecie, pesagemMinKg } from '../../../constants/especies';
import { supabase } from '../../../lib/supabase';
import { SearchableSelect } from '../../../components/Forms/SearchableSelect';
import { DateInput } from '../../../components/Form/DateInput';
import { STATUS_SEM_PESAGEM } from '../../../utils/zootecnia';
import toast from 'react-hot-toast';
import {
  salvarManejoSanitario,
  usuarioAtualId,
  type HealthItem,
} from '../../../lib/offlineJobHandlers';
import { executarSessaoCurral } from '../../../lib/sessaoCurral';
import { SessaoCurralPanel } from '../../../components/Modals/SessaoCurralPanel';
import { useConfirm } from '../../../contexts/ConfirmContext';
import {
  SANITARIO_VAZIO,
  TIPOS_PESAGEM,
  agruparRemanejamentos,
  comUuidEstavel,
  destinoPorFaixa,
  eccValido,
  montarItensSanitarios,
  resumirOperacoes,
  textoOperacao,
  validarSessaoCurral,
  type FaixaApartacao,
  type ResumoSessao,
  type SanitarioSessao,
  type TipoPesagem,
} from '../../../utils/curral';
import { erroDaDose, resumoDaDose } from '../../../utils/dose';
import { hojeBrasilia } from '../../../utils/date';

/** Marcas por animal da "Sessão de curral" (REB-35). */
interface ExtrasCurral {
  ecc?: string;
  castrar?: boolean;
  desmamar?: boolean;
  /** undefined = usa o destino sugerido pela faixa; '' = fica onde está. */
  destinoManual?: string;
}
/** Faixa aceita pelo banco (chk_pesagens_peso_faixa). */
const PESO_MAX_KG = 1500;
const parsePesoKg = (raw: unknown): number =>
  parseFloat(
    String(raw ?? '')
      .trim()
      .replace(',', '.')
  );

interface QuickManejoModalProps {
  isOpen: boolean;
  onClose: () => void;
  animals: any[];
  activeTenantId: string;
  activeFarmId: string;
  insertPayload: any;
  onSuccess: () => void;
  /** Abre já no manejo sanitário, com o tipo escolhido (ex.: vermífugo). */
  manejoInicial?: { tipo: string; titulo: string; via: string };
}

export const QuickManejoModal: React.FC<QuickManejoModalProps> = ({
  isOpen,
  onClose,
  animals: animaisRecebidos,
  activeTenantId,
  activeFarmId,
  insertPayload,
  onSuccess,
  manejoInicial,
}) => {
  // Animal baixado (vendido, morto, abatido, descartado…) não recebe pesagem nem manejo.
  // O servidor recusa evento posterior à saída; o filtro daqui evita montar o manejo à toa.
  const animals = React.useMemo(
    () =>
      (animaisRecebidos || []).filter((a) => !STATUS_SEM_PESAGEM.includes(String(a?.status ?? ''))),
    [animaisRecebidos]
  );
  // Chave estável: o pai (ex.: dossiê) recria o array a cada render e isso zerava o peso digitado.
  const animalIdsKey = animals.map((a) => a.id).join(',');
  const [activeTab, setActiveTab] = useState<'PESO' | 'SANIDADE'>(
    manejoInicial ? 'SANIDADE' : 'PESO'
  );
  const [isSubmitting, setIsSubmitting] = useState(false);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);

  // States for Weighing (Pesagem)
  const [weightData, setWeightData] = useState(() => ({
    peso: '',
    data_pesagem: hojeBrasilia(),
    observacao: '',
  }));

  // Pesagem em LOTE: um peso por animal (antes o mesmo peso era gravado para todos).
  const [pesosPorAnimal, setPesosPorAnimal] = useState<Record<string, string>>({});
  const [linhaErro, setLinhaErro] = useState<Record<string, string>>({});

  // REB-34/35: condição da pesagem e "Nesta passada"
  const { confirm } = useConfirm();
  const [tipoPesagem, setTipoPesagem] = useState<TipoPesagem>('ROTINA');
  const [emJejum, setEmJejum] = useState(false);
  const [extras, setExtras] = useState<Record<string, ExtrasCurral>>({});
  const [faixas, setFaixas] = useState<FaixaApartacao[]>([]);
  const [sanitarioSessao, setSanitarioSessao] = useState<SanitarioSessao>(SANITARIO_VAZIO);
  const [metodoCastracao, setMetodoCastracao] = useState('CIRURGICA');
  const [loteDesmamaId, setLoteDesmamaId] = useState('');
  const [resumo, setResumo] = useState<ResumoSessao | null>(null);
  const [lotes, setLotes] = useState<{ id: string; nome: string }[]>([]);
  /** Mesma chave em todas as tentativas de salvar da sessão (remanejamento não duplica). */
  const sessaoIdRef = React.useRef<string | null>(null);
  /** O que a sessão já gravou ou pôs na fila: salvar de novo não repete. */
  const feitasRef = React.useRef(new Set<string>());
  const uuidsSanidadeRef = React.useRef(new Map<string, string>());

  // States for Sanitary (Sanidade)
  const [healthData, setHealthData] = useState(() => ({
    tipo: 'vacina',
    data_manejo: hojeBrasilia(),
    titulo: '',
    produto: '',
    produto_id: '' as string,
    produto_custo_medio: 0 as number,
    dose: '',
    via_aplicacao: 'IM',
    local_aplicacao: '',
    carencia_dias: '0',
    lote_produto: '',
    validade_produto: '',
    observacao: '',
    status: 'REALIZADO',
  }));

  // Products from inventory
  const [availableProducts, setAvailableProducts] = useState<any[]>([]);
  const [depositos, setDepositos] = useState<Array<{ id: string; nome: string }>>([]);
  const [depositoId, setDepositoId] = useState('');

  // Reset forms on open/change animal
  useEffect(() => {
    if (isOpen && animals && animals.length > 0) {
      // eslint-disable-next-line react-hooks/set-state-in-effect
      setErrorMsg(null);
      // Se for apenas 1 animal, pré-preenche o peso. Em lote, cada animal tem o seu campo (em branco).

      setPesosPorAnimal({});
      setLinhaErro({});
      setTipoPesagem('ROTINA');
      setEmJejum(false);
      setExtras({});
      setFaixas([]);
      setSanitarioSessao(SANITARIO_VAZIO);
      setLoteDesmamaId('');
      setResumo(null);
      sessaoIdRef.current = null;
      feitasRef.current = new Set();
      uuidsSanidadeRef.current.clear();
      const defaultPeso =
        animals.length === 1 && animals[0].peso_atual ? animals[0].peso_atual.toString() : '';
      setWeightData({
        peso: defaultPeso,
        data_pesagem: hojeBrasilia(),
        observacao: '',
      });
      setHealthData({
        tipo: manejoInicial?.tipo ?? 'vacina',
        data_manejo: hojeBrasilia(),
        titulo: manejoInicial?.titulo ?? '',
        produto: '',
        produto_id: '',
        produto_custo_medio: 0,
        dose: '',
        via_aplicacao: manejoInicial?.via ?? 'IM',
        local_aplicacao: '',
        carencia_dias: '0',
        lote_produto: '',
        validade_produto: '',
        observacao: '',
        status: 'REALIZADO',
      });

      // SAN-13: depósitos ativos da fazenda para escolher de onde baixa o estoque.
      setDepositoId('');
      let dq = supabase
        .from('depositos')
        .select('id, nome')
        .eq('tenant_id', activeTenantId)
        .eq('status', 'ativo')
        .is('deleted_at', null);
      if (activeFarmId) {
        dq = dq.or(`fazenda_id.eq.${activeFarmId},fazenda_id.is.null`);
      }
      dq.order('created_at').then(({ data }) => {
        setDepositos((data as Array<{ id: string; nome: string }>) ?? []);
      });

      // Fetch products from inventory (storable, with custo_medio)
      // SAN-13: só produtos de categorias ligadas à Sanidade (mesma regra do carrinho);
      // ração, sal e diesel não aparecem para baixa de manejo.
      buscarProdutosDoCarrinho(activeTenantId, 'bovinocultura_sanidade', 'movement').then(
        ({ data }) => {
          if (data) {
            setAvailableProducts(
              [...data].sort((a: any, b: any) => String(a.nome).localeCompare(String(b.nome)))
            );
          }
        }
      );

      // Lotes ativos (destino da apartação e da desmama)
      let qLotes = supabase
        .from('lotes')
        .select('id, nome, especie_id')
        .eq('tenant_id', activeTenantId)
        .eq('status', 'ATIVO')
        .is('deleted_at', null)
        .order('nome');
      if (activeFarmId) {
        qLotes = qLotes.eq('fazenda_id', activeFarmId);
      }
      qLotes.then(({ data }) => {
        if (data) {
          // apartação só leva para lote da mesma espécie dos animais marcados
          setLotes(data.filter(daMesmaEspecie(animals?.[0]?.especie_id)));
        }
      });
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [isOpen, animalIdsKey, activeTenantId]);

  if (!isOpen || !animals || animals.length === 0) {
    return null;
  }

  const ehCastravel = (a: any) =>
    String(a.sexo ?? '')
      .toUpperCase()
      .startsWith('M') && !a.castrado;

  /** Destino da linha: o escolhido à mão, senão o sugerido pela faixa do peso digitado ('' = fica). */
  const destinoDaLinha = (a: any): string => {
    const ex = extras[a.id];
    if (ex?.destinoManual !== undefined) {
      return ex.destinoManual;
    }
    const bruto = animals.length > 1 ? pesosPorAnimal[a.id] : weightData.peso;
    return destinoPorFaixa(parsePesoKg(bruto), faixas) ?? '';
  };

  const patchExtras = (id: string, patch: Partial<ExtrasCurral>) =>
    setExtras((prev) => ({ ...prev, [id]: { ...prev[id], ...patch } }));

  const fazendaDoAnimal = (a: any): string =>
    (insertPayload?.fazenda_id || a.fazenda_id || activeFarmId || '') as string;

  /** ECC, apartação, castrar e desmamar de um animal (linha extra sob o peso). */
  const renderExtras = (a: any) => {
    const ex = extras[a.id] ?? {};
    const miniCampo: React.CSSProperties = {
      padding: '5px 8px',
      borderRadius: '8px',
      border: '1px solid hsl(var(--border))',
      background: 'hsl(var(--bg-card))',
      color: 'hsl(var(--text-main))',
      fontSize: '11px',
      fontWeight: 700,
    };
    return (
      <div
        style={{
          gridColumn: 'span 2',
          display: 'flex',
          alignItems: 'center',
          gap: '10px',
          flexWrap: 'wrap',
          fontSize: '11px',
          color: 'hsl(var(--text-muted))',
        }}
      >
        <label style={{ display: 'flex', alignItems: 'center', gap: '4px' }}>
          ECC
          <input
            aria-label={`ECC do animal ${a.brinco}`}
            inputMode="numeric"
            maxLength={1}
            value={ex.ecc ?? ''}
            disabled={isSubmitting}
            onChange={(e) => patchExtras(a.id, { ecc: e.target.value })}
            style={{
              ...miniCampo,
              width: '38px',
              textAlign: 'center',
              borderColor: ex.ecc && !eccValido(ex.ecc) ? '#ef4444' : undefined,
            }}
          />
        </label>
        <label style={{ display: 'flex', alignItems: 'center', gap: '4px' }}>
          Apartar para
          <select
            aria-label={`Lote de destino do animal ${a.brinco}`}
            value={destinoDaLinha(a)}
            disabled={isSubmitting}
            onChange={(e) => patchExtras(a.id, { destinoManual: e.target.value })}
            style={{ ...miniCampo, maxWidth: '140px' }}
          >
            <option value="">Fica onde está</option>
            {lotes
              .filter((l) => l.id !== a.lote_id)
              .map((l) => (
                <option key={l.id} value={l.id}>
                  {l.nome}
                </option>
              ))}
          </select>
        </label>
        <label
          style={{ display: 'flex', alignItems: 'center', gap: '4px' }}
          title={ehCastravel(a) ? undefined : 'Só macho inteiro pode ser castrado.'}
        >
          <input
            type="checkbox"
            aria-label={`Castrar o animal ${a.brinco}`}
            checked={!!ex.castrar && ehCastravel(a)}
            disabled={isSubmitting || !ehCastravel(a)}
            onChange={(e) => patchExtras(a.id, { castrar: e.target.checked })}
          />
          Castrar
        </label>
        <label
          style={{ display: 'flex', alignItems: 'center', gap: '4px' }}
          title={a.data_nascimento ? undefined : 'Sem data de nascimento.'}
        >
          <input
            type="checkbox"
            aria-label={`Desmamar o animal ${a.brinco}`}
            checked={!!ex.desmamar}
            disabled={isSubmitting || !a.data_nascimento}
            onChange={(e) => patchExtras(a.id, { desmamar: e.target.checked })}
          />
          Desmamar
        </label>
      </div>
    );
  };

  /** Grava a sessão na ordem pesagens → sanitário → castração → desmama → remanejamentos. */
  const gravarSessao = async (payloads: Record<string, unknown>[], pesados: any[]) => {
    if (!sessaoIdRef.current) {
      sessaoIdRef.current = crypto.randomUUID();
    }
    const userId = await usuarioAtualId();
    const castrar = animals.filter((a) => extras[a.id]?.castrar && ehCastravel(a));
    const desmamar = animals.filter((a) => extras[a.id]?.desmamar);
    const idsDesmamaMovidos = new Set(loteDesmamaId ? desmamar.map((a) => a.id) : []);
    const resultados = await executarSessaoCurral({
      tenantId: activeTenantId,
      sessaoId: sessaoIdRef.current,
      feitas: feitasRef.current,
      data: weightData.data_pesagem,
      pesagens: payloads as never,
      brincos: Object.fromEntries(pesados.map((a) => [a.id, String(a.brinco ?? '')])),
      sanitario: sanitarioSessao.ativo
        ? montarItensSanitarios(
            sanitarioSessao,
            pesados.map((a) => ({ id: a.id, fazenda_id: fazendaDoAnimal(a) })),
            weightData.data_pesagem,
            activeFarmId
          )
        : [],
      castracao:
        castrar.length > 0
          ? { animalIds: castrar.map((a) => a.id), metodo: metodoCastracao }
          : null,
      desmama:
        desmamar.length > 0
          ? {
              fazendaId: fazendaDoAnimal(desmamar[0]),
              itens: desmamar.map((a) => {
                const v = parsePesoKg(animals.length > 1 ? pesosPorAnimal[a.id] : weightData.peso);
                return { animal_id: a.id, peso: v > 0 ? String(v) : null };
              }),
              loteDestinoId: loteDesmamaId || null,
            }
          : null,
      remanejamentos: agruparRemanejamentos(
        animals
          .filter((a) => !idsDesmamaMovidos.has(a.id))
          .map((a) => ({
            animalId: a.id,
            loteOrigemId: (a.lote_id as string | null) ?? null,
            loteDestinoId: destinoDaLinha(a) || null,
          }))
      ),
      userId,
      nomeLote: (id) => lotes.find((l) => l.id === id)?.nome ?? id.slice(0, 8),
      confirmarDesmama: (mensagem) =>
        confirm({
          title: 'Confirmar a desmama destes animais?',
          description: `Fora da idade usual (90 a 365 dias) ou já desmamados: ${mensagem}.`,
          confirmText: 'Confirmar',
          cancelText: 'Voltar',
        }),
    });
    const r = resumirOperacoes(resultados);
    onSuccess();
    if (r.completo) {
      // eslint-disable-next-line require-atomic-updates -- a sessão só é zerada depois de gravar tudo
      sessaoIdRef.current = null;
      // eslint-disable-next-line require-atomic-updates -- idem
      feitasRef.current = new Set();
      const soPesagens = r.operacoes.length === 1 && r.operacoes[0].chave === 'PESAGENS';
      if (soPesagens && r.operacoes[0].status === 'fila') {
        toast(
          concordar(
            `📵 Sem conexão: ${payloads.length} pesagem(ns) guardada(s) neste aparelho. Serão enviadas automaticamente quando o sinal voltar.`
          ),
          { duration: 9000 }
        );
      } else if (soPesagens) {
        toast.success(
          payloads.length === 1
            ? `Pesagem registrada: ${Number(payloads[0].peso).toLocaleString('pt-BR')} kg.`
            : `${quantos(payloads.length, 'pesagem registrada', 'pesagens registradas')}.`
        );
      } else {
        toast.success(r.operacoes.map(textoOperacao).join('\n') || 'Sessão gravada.', {
          duration: 9000,
        });
      }
      onClose();
      return;
    }
    setResumo(r);
  };

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (activeTab === 'PESO') {
      await handleWeightSubmit();
    } else {
      await handleHealthSubmit();
    }
  };

  const handleWeightSubmit = async () => {
    const hojeLocal = hojeBrasilia();
    if (weightData.data_pesagem && weightData.data_pesagem > hojeLocal) {
      setErrorMsg('A data da pesagem não pode estar no futuro.');
      return;
    }

    const emLote = animals.length > 1;
    const pesoMinimo = pesagemMinKg(animals[0]?.especie_id);
    // Peso de cada animal (lote: lista individual; animal único: campo único).
    const pesoDe = (anim: any): number =>
      parsePesoKg(emLote ? pesosPorAnimal[anim.id] : weightData.peso);
    const erros: Record<string, string> = {};
    const aGravar = animals.filter((anim) => {
      const bruto = emLote ? pesosPorAnimal[anim.id] : weightData.peso;
      if (bruto == null || String(bruto).trim() === '') {
        return false; // em lote, linha em branco = animal não pesado agora
      }
      const v = pesoDe(anim);
      if (isNaN(v) || v < pesoMinimo || v > PESO_MAX_KG) {
        erros[anim.id] = `Informe um peso entre ${quantia(pesoMinimo)} e ${PESO_MAX_KG} kg`;
      }
      return true;
    });
    setLinhaErro(erros);

    if (aGravar.length === 0) {
      setErrorMsg(
        emLote
          ? 'Digite o peso de pelo menos um animal da lista.'
          : 'Por favor, insira um peso válido maior que zero.'
      );
      return;
    }
    if (Object.keys(erros).length > 0) {
      const primeiro = animals.find((a) => erros[a.id]);
      setErrorMsg(
        concordar(
          `Corrija os pesos destacados (${Object.keys(erros).length} animal(is)). O peso deve estar entre ${quantia(pesoMinimo)} e ${PESO_MAX_KG} kg.`
        )
      );
      if (primeiro) {
        document.getElementById(`qm-peso-${animals.indexOf(primeiro)}`)?.focus();
      }
      return;
    }

    const erroSessao = validarSessaoCurral({
      linhas: animals.map((a) => ({
        brinco: String(a.brinco ?? ''),
        ecc: extras[a.id]?.ecc,
        desmamar: !!extras[a.id]?.desmamar,
        data_nascimento: a.data_nascimento,
        fazenda_id: fazendaDoAnimal(a),
      })),
      pesados: aGravar.map((a) => ({ fazenda_id: fazendaDoAnimal(a) })),
      faixas,
      sanitario: sanitarioSessao,
      data: weightData.data_pesagem,
      fazendaPadrao: activeFarmId,
    });
    if (erroSessao) {
      setErrorMsg(erroSessao);
      return;
    }

    setIsSubmitting(true);
    setErrorMsg(null);

    try {
      const payloads = aGravar.map((anim) => ({
        animal_id: anim.id,
        peso: pesoDe(anim),
        data_pesagem: weightData.data_pesagem,
        tipo: extras[anim.id]?.desmamar ? 'DESMAMA' : tipoPesagem,
        em_jejum: emJejum,
        origem: 'MANUAL',
        ...(eccValido(extras[anim.id]?.ecc) ? { ecc: Number(extras[anim.id]?.ecc) } : {}),
        observacao:
          weightData.observacao ||
          (animals.length > 1 ? 'Manejo Rápido em Lote' : 'Registrado via Manejo Rápido'),
        ...insertPayload,
        // Em modo Multi-Fazenda/global, insertPayload.fazenda_id vem null —
        // cai pro fazenda_id do próprio animal em vez de gravar sem fazenda.
        fazenda_id: insertPayload.fazenda_id || (anim as any).fazenda_id || null,
      }));

      // Sem sinal a pesagem fica guardada neste aparelho e é enviada quando a conexão voltar;
      // o resumo por operação diz o que entrou e o que ficou pendente.
      await gravarSessao(payloads, aGravar);
    } catch (err: any) {
      console.error('Erro ao salvar pesagem rápida:', err);
      const msg: string = err?.message || '';
      setErrorMsg(
        /chk_pesagens_peso_faixa/i.test(msg)
          ? `O banco recusou um dos pesos: use valores entre ${quantia(pesoMinimo)} e ${PESO_MAX_KG} kg.`
          : err?.code === '23505' || /duplicate key|ux_pesagens/i.test(msg)
            ? 'Algum animal já tem pesagem nesta data. Escolha outra data ou remova-o da lista.'
            : msg || 'Erro inesperado ao registrar pesagem.'
      );
    } finally {
      setIsSubmitting(false);
    }
  };

  // casco e dentes são serviço: não levam produto do estoque, dose nem carência
  const servico = ehProcedimento(healthData.tipo);
  const soTropa = animals.length > 0 && animals.every((a) => a.especie_id === 'equino');

  const resumoDose = resumoDaDose(
    healthData.dose,
    animals.map((a) => (a as { peso_atual?: number | null }).peso_atual),
    availableProducts.find((p) => p.id === healthData.produto_id)?.unidade
  );

  const handleHealthSubmit = async () => {
    if (!healthData.titulo) {
      setErrorMsg('Por favor, informe o título/descrição do manejo.');
      return;
    }
    if (!servico && !healthData.produto_id) {
      setErrorMsg('Por favor, selecione o produto do estoque.');
      return;
    }
    if (
      !servico &&
      healthData.status !== 'PENDENTE' &&
      healthData.validade_produto &&
      healthData.validade_produto < healthData.data_manejo
    ) {
      setErrorMsg('Frasco vencido: a validade é anterior à data do manejo.');
      return;
    }
    // Sem dose o estoque baixava 1 unidade POR ANIMAL (300 cabeças = 300 frascos).
    // Vale também para o agendado: a confirmação depois usa esta mesma dose (SAN-02).
    const erroDose = servico
      ? null
      : erroDaDose(
          healthData.dose,
          availableProducts.find((p) => p.id === healthData.produto_id)?.unidade
        );
    if (erroDose) {
      setErrorMsg(erroDose);
      return;
    }

    setIsSubmitting(true);
    setErrorMsg(null);

    try {
      // Mesma RPC transacional da tela de Sanidade: grava o manejo, o custo por animal
      // e a BAIXA DE ESTOQUE (convertendo a dose p/ a unidade do cadastro do produto),
      // com carência de abate herdada do produto e validações no servidor. Antes este
      // caminho inseria direto nas tabelas: não baixava estoque e, se o custo falhasse,
      // só dava console.error (manejo gravado sem custo).
      const porFazenda = new Map<string, any[]>();
      for (const anim of animals) {
        const fazendaId = (insertPayload.fazenda_id ||
          (anim as any).fazenda_id ||
          activeFarmId) as string;
        const itemPayload = {
          animal_id: anim.id,
          tipo: healthData.tipo,
          titulo: healthData.titulo,
          data_manejo: healthData.data_manejo,
          ...(servico
            ? { produto: healthData.titulo }
            : {
                produto: healthData.produto,
                produto_id: healthData.produto_id,
                deposito_id: depositoId || undefined,
                dose: healthData.dose || null,
                via_aplicacao: healthData.via_aplicacao || null,
                local_aplicacao: healthData.local_aplicacao || null,
                carencia_abate_dias: parseInt(healthData.carencia_dias) || 0,
                lote_produto: healthData.lote_produto.trim() || undefined,
                validade_produto: healthData.validade_produto || undefined,
              }),
          observacao:
            healthData.observacao ||
            (animals.length > 1 ? 'Manejo Rápido em Lote' : 'Registrado via Manejo Rápido'),
          status: healthData.status,
        };
        porFazenda.set(fazendaId, [...(porFazenda.get(fazendaId) || []), itemPayload]);
      }

      let guardados = 0;
      for (const [fazendaId, itensPorAnimal] of porFazenda) {
        // SAN-13: vários animais do mesmo manejo = UMA linha de sanidade e UM movimento de estoque.
        const itens: Record<string, unknown>[] =
          itensPorAnimal.length > 1
            ? [
                {
                  ...itensPorAnimal[0],
                  animal_id: undefined,
                  animal_ids: itensPorAnimal.map((i) => i.animal_id),
                },
              ]
            : itensPorAnimal;
        // eslint-disable-next-line no-await-in-loop
        const destino = await salvarManejoSanitario(
          comUuidEstavel(itens, fazendaId, uuidsSanidadeRef.current) as unknown as HealthItem[],
          { tenantId: activeTenantId, fazendaId }
        );
        if (destino === 'queued') {
          guardados += itensPorAnimal.length;
        }
      }
      uuidsSanidadeRef.current.clear();
      if (guardados > 0) {
        toast(
          concordar(
            `📵 Sem conexão: manejo de ${guardados} animal(is) guardado neste aparelho. Será enviado automaticamente quando o sinal voltar (o estoque só baixa no envio).`
          ),
          { duration: 9000 }
        );
      } else {
        toast.success(
          healthData.status === 'PENDENTE'
            ? concordar(`Manejo agendado para ${animals.length} animal(is).`)
            : concordar(`Manejo registrado em ${animals.length} animal(is).`)
        );
      }

      onSuccess();
      onClose();
    } catch (err: any) {
      console.error('Erro ao salvar manejo sanitário rápido:', err);
      setErrorMsg(err.message || 'Erro inesperado ao registrar manejo sanitário.');
    } finally {
      setIsSubmitting(false);
    }
  };

  return (
    <SidePanel
      isOpen={isOpen}
      onClose={onClose}
      onSubmit={handleSubmit}
      erro={errorMsg}
      title="Manejo Rápido"
      subtitle={
        animals.length === 1
          ? `Registrar evento zootécnico para o animal ${comoSeChama(animals[0])}`
          : `Registrar evento em lote para ${quantos(animals.length, 'animal selecionado', 'animais selecionados')}`
      }
      icon={Activity}
      loading={isSubmitting}
      submitLabel={activeTab === 'PESO' ? 'Registrar Pesagem' : 'Registrar Manejo Sanitário'}
      size="medium"
    >
      {/* Segmented Control */}
      <div className="tauze-field-group" style={{ gridColumn: 'span 2', marginBottom: '8px' }}>
        <div className="tauze-segmented-control">
          <button
            type="button"
            className={`segment-item ${activeTab === 'PESO' ? 'active' : ''}`}
            onClick={() => {
              setActiveTab('PESO');
              setErrorMsg(null);
            }}
            style={{ display: 'flex', alignItems: 'center', justifyContent: 'center', gap: '8px' }}
          >
            <Scale size={16} />
            Pesagem
          </button>
          <button
            type="button"
            className={`segment-item ${activeTab === 'SANIDADE' ? 'active' : ''}`}
            onClick={() => {
              setActiveTab('SANIDADE');
              setErrorMsg(null);
            }}
            style={{ display: 'flex', alignItems: 'center', justifyContent: 'center', gap: '8px' }}
          >
            <HeartPulse size={16} />
            Sanitário
          </button>
        </div>
      </div>

      {errorMsg && (
        <div
          data-erro-do-painel
          role="alert"
          style={{
            gridColumn: 'span 2',
            display: 'flex',
            alignItems: 'flex-start',
            gap: '10px',
            background: '#fef2f2',
            border: '1px solid #fecaca',
            color: '#dc2626',
            padding: '12px 16px',
            borderRadius: '12px',
            fontSize: '13px',
            fontWeight: 600,
            marginBottom: '8px',
          }}
        >
          <AlertCircle size={18} style={{ flexShrink: 0, marginTop: '2px' }} />
          <span>{errorMsg}</span>
        </div>
      )}

      {activeTab === 'PESO' ? (
        <div className="form-grid">
          <div className="tauze-field-group">
            <label className="tauze-label" htmlFor="qm-tipo-pesagem">
              Tipo da pesagem
            </label>
            <select
              id="qm-tipo-pesagem"
              className="tauze-input"
              value={tipoPesagem}
              disabled={isSubmitting}
              onChange={(e) => setTipoPesagem(e.target.value as TipoPesagem)}
            >
              {TIPOS_PESAGEM.map((t) => (
                <option key={t.value} value={t.value}>
                  {t.label}
                </option>
              ))}
            </select>
          </div>
          <div className="tauze-field-group" style={{ justifyContent: 'flex-end' }}>
            <label
              className="tauze-label"
              htmlFor="qm-em-jejum"
              style={{ display: 'flex', alignItems: 'center', gap: '8px', cursor: 'pointer' }}
            >
              <input
                id="qm-em-jejum"
                type="checkbox"
                checked={emJejum}
                disabled={isSubmitting}
                onChange={(e) => setEmJejum(e.target.checked)}
              />
              Em jejum (todos desta sessão)
            </label>
          </div>
          {animals.length > 1 && (
            <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
              <label className="tauze-label">
                <Scale size={14} /> Peso de cada animal (kg)
              </label>
              <div
                style={{
                  maxHeight: '300px',
                  overflowY: 'auto',
                  border: '1px solid hsl(var(--border))',
                  borderRadius: '12px',
                }}
              >
                {animals.map((anim, i) => (
                  <div
                    key={anim.id}
                    style={{
                      display: 'grid',
                      gridTemplateColumns: '1fr 140px',
                      alignItems: 'center',
                      gap: '10px',
                      padding: '8px 12px',
                      borderBottom: '1px solid hsl(var(--border) / 0.5)',
                    }}
                  >
                    <div>
                      <div style={{ fontWeight: 800, fontSize: '13px' }}>#{anim.brinco}</div>
                      {anim.peso_atual ? (
                        <div style={{ fontSize: '10px', color: 'hsl(var(--text-muted))' }}>
                          último peso: {decimal(anim.peso_atual, 1)} kg
                        </div>
                      ) : null}
                    </div>
                    <div>
                      <CampoNumero
                        casas={1}
                        id={`qm-peso-${i}`}
                        className="tauze-input"
                        placeholder="kg"
                        value={pesosPorAnimal[anim.id] ?? ''}
                        disabled={isSubmitting}
                        autoFocus={i === 0}
                        onChange={(e) => {
                          const v = e.target.value;
                          setPesosPorAnimal((prev) => ({ ...prev, [anim.id]: v }));
                          setLinhaErro((prev) => {
                            if (!prev[anim.id]) {
                              return prev;
                            }
                            const { [anim.id]: _removido, ...resto } = prev;
                            return resto;
                          });
                        }}
                        onKeyDown={(e) => {
                          if (e.key === 'Enter' || e.key === 'ArrowDown') {
                            // Enter avança para o próximo animal (não envia o painel).
                            e.preventDefault();
                            const prox = document.getElementById(
                              `qm-peso-${i + 1}`
                            ) as HTMLInputElement | null;
                            if (prox) {
                              prox.focus();
                              prox.select();
                            }
                          } else if (e.key === 'ArrowUp') {
                            e.preventDefault();
                            (
                              document.getElementById(`qm-peso-${i - 1}`) as HTMLInputElement | null
                            )?.focus();
                          }
                        }}
                        style={{
                          textAlign: 'right',
                          fontWeight: 800,
                          borderColor: linhaErro[anim.id] ? '#ef4444' : undefined,
                        }}
                      />
                      {linhaErro[anim.id] && (
                        <div
                          role="alert"
                          style={{
                            fontSize: '10px',
                            fontWeight: 800,
                            color: '#ef4444',
                            marginTop: '2px',
                          }}
                        >
                          {linhaErro[anim.id]}
                        </div>
                      )}
                    </div>
                    {renderExtras(anim)}
                  </div>
                ))}
              </div>
              <span
                style={{
                  fontSize: '11px',
                  color: 'hsl(var(--text-muted))',
                  marginTop: '4px',
                  display: 'block',
                }}
              >
                Enter avança para o próximo animal. Animais deixados em branco não recebem pesagem.
              </span>
            </div>
          )}

          {animals.length === 1 && (
            <div className="tauze-field-group">
              <label className="tauze-label">
                <Scale size={14} /> Peso Atual (kg)
              </label>
              <div style={{ position: 'relative', display: 'flex', alignItems: 'center' }}>
                <CampoNumero
                  casas={1}
                  className="tauze-input"
                  placeholder="0,0"
                  value={weightData.peso}
                  onChange={(e) => setWeightData({ ...weightData, peso: e.target.value })}
                  required={animals.length === 1}
                  disabled={isSubmitting}
                  style={{ paddingRight: '48px', fontSize: '16px', fontWeight: 800 }}
                  autoFocus
                />
                <span
                  style={{
                    position: 'absolute',
                    right: '16px',
                    fontSize: '12px',
                    fontWeight: 800,
                    color: 'hsl(var(--text-muted))',
                    background: 'rgba(0, 0, 0, 0.05)',
                    padding: '4px 8px',
                    borderRadius: '6px',
                    pointerEvents: 'none',
                  }}
                >
                  kg
                </span>
              </div>
            </div>
          )}

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Calendar size={14} /> Data da Pesagem
            </label>
            <DateInput
              className="tauze-input"
              type="date"
              value={weightData.data_pesagem}
              onChange={(e) => setWeightData({ ...weightData, data_pesagem: e.target.value })}
              required
              disabled={isSubmitting}
            />
          </div>

          {animals.length === 1 && (
            <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
              {renderExtras(animals[0])}
            </div>
          )}

          <div style={{ gridColumn: 'span 2' }}>
            <SessaoCurralPanel
              tenantId={activeTenantId}
              lotes={lotes}
              faixas={faixas}
              onFaixas={setFaixas}
              sanitario={sanitarioSessao}
              onSanitario={setSanitarioSessao}
              metodoCastracao={metodoCastracao}
              onMetodoCastracao={setMetodoCastracao}
              loteDesmamaId={loteDesmamaId}
              onLoteDesmama={setLoteDesmamaId}
              totalCastrar={animals.filter((a) => extras[a.id]?.castrar && ehCastravel(a)).length}
              totalDesmamar={animals.filter((a) => extras[a.id]?.desmamar).length}
              disabled={isSubmitting}
            />
            {resumo && (
              <div
                role="status"
                style={{
                  marginTop: '8px',
                  padding: '10px 12px',
                  borderRadius: '10px',
                  background: 'hsl(38 92% 50% / 0.1)',
                  fontSize: '12px',
                }}
              >
                <strong>
                  Resumo da passada: {resumo.entrou} entrou
                  {resumo.pendentes > 0 ? `, ${resumo.pendentes} ficou pendente` : ''}
                </strong>
                <ul style={{ margin: '4px 0 0', paddingLeft: '18px', lineHeight: 1.5 }}>
                  {resumo.operacoes.map((o) => (
                    <li key={o.chave}>{textoOperacao(o)}</li>
                  ))}
                </ul>
              </div>
            )}
          </div>

          <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
            <label className="tauze-label">
              <FileText size={14} /> Observação
            </label>
            <textarea
              className="tauze-input"
              placeholder="Ex: Animal calmo, pesagem de rotina..."
              value={weightData.observacao}
              onChange={(e) => setWeightData({ ...weightData, observacao: e.target.value })}
              disabled={isSubmitting}
              rows={3}
            />
          </div>
        </div>
      ) : (
        <div className="form-grid">
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Stethoscope size={14} /> Tipo de Manejo
            </label>
            <SearchableSelect
              value={healthData.tipo}
              onChange={(val) => setHealthData({ ...healthData, tipo: val })}
              disabled={isSubmitting}
              options={tiposDeManejoForm(soTropa ? 'equino' : null)
                .filter((t) => t.value !== 'cirurgia')
                .map((t) => ({ value: t.value, label: t.label }))}
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Calendar size={14} /> Data do Manejo
            </label>
            <DateInput
              className="tauze-input"
              type="date"
              value={healthData.data_manejo}
              onChange={(e) => setHealthData({ ...healthData, data_manejo: e.target.value })}
              required
              disabled={isSubmitting}
            />
          </div>

          <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
            <label className="tauze-label">
              <FileText size={14} /> Título / Descrição
            </label>
            <input
              className="tauze-input"
              type="text"
              placeholder={
                healthData.tipo === 'casco'
                  ? 'Ex: Casqueamento e ferradura nova'
                  : healthData.tipo === 'dentes'
                    ? 'Ex: Grosagem dos dentes'
                    : soTropa
                      ? 'Ex: Vacina contra influenza'
                      : 'Ex: Vacinação contra Febre Aftosa'
              }
              value={healthData.titulo}
              onChange={(e) => setHealthData({ ...healthData, titulo: e.target.value })}
              required
              disabled={isSubmitting}
            />
          </div>

          {!servico && (
            <>
              <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
                <label className="tauze-label">
                  <Sparkles size={14} /> Fármaco / Produto (Estoque)
                </label>
                <SearchableSelect
                  value={healthData.produto_id}
                  onChange={(val: string) => {
                    const prod = availableProducts.find((p) => p.id === val);
                    if (prod) {
                      setHealthData({
                        ...healthData,
                        produto_id: prod.id,
                        produto: prod.nome,
                        produto_custo_medio: Number(prod.custo_medio || 0),
                        // o servidor aplica a carência do cadastro; mostrar 0 fazia parecer que não havia (V-15)
                        carencia_dias: String(
                          Math.max(
                            Number(prod.carencia_abate_dias) || 0,
                            Number(prod.carencia_dias) || 0
                          )
                        ),
                      });
                      // SAN-13: sugere o depósito com maior saldo do produto (o usuário pode trocar)
                      if (depositos.length > 1) {
                        void supabase
                          .from('saldos_estoque')
                          .select('deposito_id, quantidade')
                          .eq('produto_id', prod.id)
                          .in(
                            'deposito_id',
                            depositos.map((d) => d.id)
                          )
                          .gt('quantidade', 0)
                          .order('quantidade', { ascending: false })
                          .limit(1)
                          .then(({ data }) => {
                            const melhor = (data as Array<{ deposito_id: string }> | null)?.[0];
                            if (melhor) {
                              setDepositoId((atual) => atual || melhor.deposito_id);
                            }
                          });
                      }
                    }
                  }}
                  options={availableProducts.map((p) => ({
                    value: p.id,
                    label: `${p.nome} (${p.unidade || 'UN'}) — R$ ${decimal(p.custo_medio || 0, 2)}/un`,
                  }))}
                  placeholder="Selecione o produto do estoque..."
                  disabled={isSubmitting}
                />
                {depositos.length > 1 && (
                  <div style={{ marginTop: '8px' }}>
                    <label className="tauze-label">Depósito de onde baixa o estoque</label>
                    <SearchableSelect
                      value={depositoId}
                      onChange={(v: string) => setDepositoId(v)}
                      options={[
                        { value: '', label: 'Padrão da fazenda' },
                        ...depositos.map((d) => ({ value: d.id, label: d.nome })),
                      ]}
                      placeholder="Padrão da fazenda"
                      disabled={isSubmitting}
                    />
                  </div>
                )}
                {healthData.produto_custo_medio > 0 && (
                  <div
                    style={{
                      fontSize: '10px',
                      color: '#10b981',
                      fontWeight: 700,
                      marginTop: '4px',
                    }}
                  >
                    ✅ Custo unitário: R$ {decimal(healthData.produto_custo_medio, 2)}
                  </div>
                )}
              </div>

              <div className="tauze-field-group">
                <label className="tauze-label">
                  <Hash size={14} /> Dose {animals.length > 1 ? 'por animal' : ''}
                </label>
                <input
                  className="tauze-input"
                  type="text"
                  placeholder="Ex.: 5 ml ou 1 ml/50 kg"
                  value={healthData.dose}
                  onChange={(e) => setHealthData({ ...healthData, dose: e.target.value })}
                  disabled={isSubmitting}
                />
                {resumoDose && (
                  <div
                    style={{
                      fontSize: '10px',
                      color: 'hsl(var(--text-muted))',
                      fontWeight: 700,
                      marginTop: '4px',
                    }}
                  >
                    {resumoDose}
                  </div>
                )}
              </div>

              <div className="tauze-field-group">
                <label className="tauze-label">
                  <Hash size={14} /> Lote do frasco
                </label>
                <input
                  className="tauze-input"
                  type="text"
                  placeholder="Ex: L2406-A"
                  maxLength={60}
                  value={healthData.lote_produto}
                  onChange={(e) => setHealthData({ ...healthData, lote_produto: e.target.value })}
                  disabled={isSubmitting}
                />
              </div>

              <div className="tauze-field-group">
                <label className="tauze-label">
                  <Hash size={14} /> Validade do frasco
                </label>
                <input
                  className="tauze-input"
                  type="date"
                  value={healthData.validade_produto}
                  onChange={(e) =>
                    setHealthData({ ...healthData, validade_produto: e.target.value })
                  }
                  disabled={isSubmitting}
                />
              </div>

              <div className="tauze-field-group">
                <label className="tauze-label">
                  <Activity size={14} /> Via de Aplicação
                </label>
                <SearchableSelect
                  value={healthData.via_aplicacao}
                  onChange={(val) => setHealthData({ ...healthData, via_aplicacao: val })}
                  disabled={isSubmitting}
                  options={[
                    { value: 'IM', label: 'Intramuscular (IM)' },
                    { value: 'SC', label: 'Subcutânea (SC)' },
                    { value: 'ORAL', label: 'Oral' },
                    { value: 'TOPICO', label: 'Tópico' },
                    { value: 'IV', label: 'Intravenosa (IV)' },
                  ]}
                />
              </div>

              <div className="tauze-field-group">
                <label className="tauze-label">
                  <AlertCircle size={14} /> Carência (Dias)
                </label>
                <CampoNumero
                  casas={0}
                  className="tauze-input"
                  min="0"
                  placeholder="0"
                  value={healthData.carencia_dias}
                  onChange={(e) => setHealthData({ ...healthData, carencia_dias: e.target.value })}
                  disabled={isSubmitting}
                />
              </div>

              <div className="tauze-field-group">
                <label className="tauze-label">
                  <Hash size={14} /> Local de Aplicação
                </label>
                <input
                  className="tauze-input"
                  type="text"
                  placeholder="Ex: Tábua do pescoço"
                  value={healthData.local_aplicacao}
                  onChange={(e) =>
                    setHealthData({ ...healthData, local_aplicacao: e.target.value })
                  }
                  disabled={isSubmitting}
                />
              </div>
            </>
          )}
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Activity size={14} /> Status
            </label>
            <SearchableSelect
              value={healthData.status}
              onChange={(val) => setHealthData({ ...healthData, status: val })}
              disabled={isSubmitting}
              options={[
                { value: 'REALIZADO', label: 'Realizado' },
                { value: 'PENDENTE', label: 'Pendente' },
              ]}
            />
          </div>

          <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
            <label className="tauze-label">
              <FileText size={14} /> Observações
            </label>
            <textarea
              className="tauze-input"
              placeholder="Ex: Aplicação tranquila..."
              value={healthData.observacao}
              onChange={(e) => setHealthData({ ...healthData, observacao: e.target.value })}
              disabled={isSubmitting}
              rows={2}
            />
          </div>
        </div>
      )}

      <style>{`
        .tauze-segmented-control {
          display: flex;
          background: hsl(var(--bg-main));
          padding: 6px;
          border-radius: 16px;
          gap: 6px;
          border: 1px solid hsl(var(--border));
          width: 100%;
        }

        .segment-item {
          flex: 1;
          padding: 12px;
          font-size: 12px;
          font-weight: 800;
          color: hsl(var(--text-muted));
          border-radius: 12px;
          transition: all 0.2s;
          background: transparent;
          border: none;
          cursor: pointer;
        }

        .segment-item.active {
          background: hsl(var(--bg-card));
          color: hsl(var(--brand));
          box-shadow: var(--shadow-md);
        }

        [data-theme='dark'] .segment-item.active {
          background: hsl(var(--bg-card));
          color: hsl(var(--brand));
        }
      `}</style>
    </SidePanel>
  );
};
