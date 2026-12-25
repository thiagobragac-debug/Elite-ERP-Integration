import React, { useMemo, useState } from 'react';
import toast from 'react-hot-toast';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { Fuel, Gauge, TriangleAlert, Timer } from 'lucide-react';
import { useLocation, useNavigate, useSearchParams } from 'react-router-dom';
import { CampoNumero } from '../../components/Form/CampoNumero';
import { supabase } from '../../lib/supabase';
import { MaisDados } from '../../components/Campo/MaisDados';
import { guardarNoCampo, lerDoCampo, nomeDoDia } from '../../lib/campoMemoria';
import { useTenantProfile } from '../../contexts/TenantContext';
import { CabecalhoDaTarefa, PeDoCampo } from '../../components/Campo/MolduraDoCampo';
import { destinoDoCampo, INICIO_DO_CAMPO } from '../../constants/tarefasDoCampo';
import { useTarefasDoCampo } from '../../hooks/useTarefasDoCampo';
import { useSemToqueDuplo } from '../../hooks/useSemToqueDuplo';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { formatDateBR, getTodayStr } from '../../utils/date';
import { listaComCache, chaveListaCampo } from '../../lib/listaComCache';
import { useMaquinasOpcoes } from './hooks/useFleetControls';
import { useUsageLog } from './hooks/useUsageLog';
import { useOperators } from './hooks/useOperators';
import { DefeitoCampo } from './components/DefeitoCampo';
import { LeitorCodigoBarras } from '../../components/Forms/LeitorCodigoBarras';
import { maquinaPeloCodigo } from './utils/maquinaPorCodigo';
import { novoId } from './utils/filaOffline';
import {
  CONSULTAS_DA_FROTA,
  enviarAbastecimento,
  enviarDefeito,
  filaAbastecimento,
  filaDefeitos,
  salvarAbastecimento,
} from './utils/filasFrota';
import { motivoDaLeitura } from './utils/leituraMedidor';
import { useFilaPendencias } from './hooks/useFilaPendencias';
import { DiaDoServico } from './components/DiaDoServico';
import { PendenciasAparelho } from './components/PendenciasAparelho';
import { CorrigirAbastecimentoGuardado } from './components/CorrigirAbastecimentoGuardado';
import { formatarMedidor, medidorAtual, unidadeMedidor, usaKm } from '../../utils/manutencaoFrota';
import { traduzErroEstoque } from '../../lib/estoqueErros';
import { listasFrotaCampo } from '../../lib/listasFrotaCampo';

const ATIVIDADES = ['Roçada', 'Adubação', 'Plantio', 'Transporte', 'Trato de gado', 'Manutenção'];

/** FRO-02: serviço de trato precisa dizer o lote ou o pasto (o servidor recusa sem isso). */
const exigeDestino = (a: string) => /(trato|silagem|distribui)/i.test(a);

/** O que o aparelho lembra entre um uso e outro (tanque, combustível, responsável). */
const lembrar = (k: string, v?: string) => {
  try {
    if (v !== undefined) {
      localStorage.setItem(`frota_campo_${k}`, v);
    }
    return localStorage.getItem(`frota_campo_${k}`) || '';
  } catch {
    return '';
  }
};

const MAX_RECENTES = 4;

type Modo = 'menu' | 'abastecer' | 'apontar' | 'defeito';
const PEDIDOS: Modo[] = ['abastecer', 'apontar', 'defeito'];
const TITULO: Record<Modo, string> = {
  menu: 'Máquinas',
  abastecer: 'Abastecer',
  apontar: 'Apontar uso',
  defeito: 'Avisar defeito',
};

/** Tela de campo (FRO-21): poucos toques, botões grandes, listas guardadas para abrir sem sinal. */
export const CampoFrota: React.FC = () => {
  // cada tarefa pedida pelo endereço começa limpa, também com esta tela já aberta
  const { key, search } = useLocation();
  return <MaquinasNoCampo key={new URLSearchParams(search).has('tarefa') ? key : 'lista'} />;
};

const MaquinasNoCampo: React.FC = () => {
  const { activeTenantId, activeFarmId, applyFarmFilter } = useFarmFilter();
  const queryClient = useQueryClient();
  const { userProfile } = useTenantProfile();
  const { motorizadas } = useMaquinasOpcoes();
  const { operadores } = useOperators();
  const { saveEntry, isSaving, opcoes, fila: filaUso, corrigirGuardado } = useUsageLog();
  const navigate = useNavigate();
  // destino no formato "lote:<id>" ou "pasto:<id>", lembrado no aparelho
  const [destinoLembrado, setDestino] = useState(lembrar('destino'));
  const [params] = useSearchParams();
  // atalho "Abastecer" do menu
  const modoPedido: Modo = PEDIDOS.find((m) => m === params.get('tarefa')) ?? 'menu';
  // de onde a pessoa veio: quem não usa o rebanho tem aqui o próprio início
  const inicioDoCampo = destinoDoCampo(useTarefasDoCampo());
  const temInicio = inicioDoCampo === INICIO_DO_CAMPO;
  const [modo, setModo] = useState<Modo>(modoPedido);
  const semToqueDuplo = useSemToqueDuplo(modo);
  // QR da máquina abre esta tela já com a máquina escolhida
  const [maquina, setMaquina] = useState(params.get('maquina') || '');
  const [litros, setLitros] = useState('');
  const [leitura, setLeitura] = useState('');
  const [cheio, setCheio] = useState(false);
  const [tanqueLembrado, setTanque] = useState(lembrar('tanque'));
  const [produto, setProduto] = useState(lembrar('produto'));
  // quem está usando o aparelho, até alguém trocar o nome
  const [responsavel, setResponsavel] = useState(
    lembrar('responsavel') || userProfile?.full_name || ''
  );
  const [atividade, setAtividade] = useState(lembrar('atividade') || ATIVIDADES[0]);
  const [horas, setHoras] = useState('');
  // veículo: hodômetro na saída e na chegada (opcional; no lugar dos quilômetros rodados)
  const [saida, setSaida] = useState('');
  const [chegada, setChegada] = useState('');
  const [dia, setDia] = useState(getTodayStr());
  /** lançamento guardado no aparelho aberto de novo no formulário (mantém o mesmo id) */
  const [corrigindo, setCorrigindo] = useState<string | null>(null);
  /** idem, para os lançados no escritório (posto ou mais de um produto), que têm painel próprio */
  const [corrigindoId, setCorrigindoId] = useState<string | null>(null);
  const [enviando, setEnviando] = useState(false);

  const { data: tanques = [], isSuccess: tanquesProntos } = useQuery({
    queryKey: ['campo_tanques', activeTenantId, activeFarmId],
    enabled: !!activeTenantId && modo === 'abastecer',
    queryFn: async () => {
      const res = await listaComCache<{ id: string; nome: string }>(
        listasFrotaCampo.tanques.chave(activeTenantId, activeFarmId),
        () => listasFrotaCampo.tanques.buscar(activeTenantId, applyFarmFilter)
      );
      return res.data || [];
    },
  });

  // o tanque lembrado pode ser de outra fazenda: sem aparecer na lista, não vale. Só há um? É ele, menos ao
  // corrigir, em que trocar o tanque sem a pessoa ver mudaria o lançamento
  let tanque = '';
  if (tanques.some((t) => t.id === tanqueLembrado)) {
    tanque = tanqueLembrado;
  } else if (tanques.length === 1 && !corrigindo) {
    tanque = tanques[0].id;
  }

  const { data: produtos = [], isSuccess: produtosProntos } = useQuery({
    queryKey: ['campo_produtos_tanque', activeTenantId, tanque],
    enabled: !!activeTenantId && !!tanque && modo === 'abastecer',
    queryFn: async () => {
      const res = await listaComCache<any>(
        listasFrotaCampo.combustiveis.chave(activeTenantId, tanque),
        () => listasFrotaCampo.combustiveis.buscar(activeTenantId, tanque) as never
      );
      return (res.data || []).map((r: any) => ({
        id: r.produto_id as string,
        nome: (r.produtos?.nome as string) || 'Produto',
        custo: Number(r.produtos?.custo_medio) || 0,
        saldo: Number(r.quantidade) || 0,
      }));
    },
  });

  const { data: ultima } = useQuery({
    queryKey: ['campo_leitura', maquina],
    enabled: !!maquina,
    queryFn: async () => {
      const { data } = await listaComCache<any>(
        chaveListaCampo('campo_leitura', activeTenantId, maquina),
        () =>
          supabase
            .from('maquinas')
            .select('horimetro_atual, quilometragem_atual, tipo_medidor, fazenda_id, nome, status')
            .eq('id', maquina)
      );
      return data?.[0] ?? null;
    },
  });
  // sem sinal, a leitura da máquina pode não estar guardada: vale a da lista (o caminhão continua em km)
  const maq = ultima ?? motorizadas.find((m) => m.id === maquina) ?? null;
  // etiqueta lida sem sinal de máquina que o aparelho nunca viu: nem a unidade do medidor se sabe
  const semFicha = !!maquina && !maq;
  const emKm = usaKm(maq?.tipo_medidor);
  const leituraAtual = maq ? medidorAtual(maq) : 0;
  const textoLeitura = formatarMedidor(leituraAtual, unidadeMedidor(maq));

  const fila = useFilaPendencias({
    fila: filaAbastecimento,
    tenantId: activeTenantId,
    rotulo: 'abastecimentos',
    enviar: enviarAbastecimento,
    aoEntregar: () => {
      queryClient.invalidateQueries({ queryKey: ['fuel_logs'] });
      queryClient.invalidateQueries({ queryKey: ['frota_maquinas_opcoes'] });
      queryClient.invalidateQueries({ queryKey: ['campo_leitura'] });
    },
  });
  const filaDefeito = useFilaPendencias({
    fila: filaDefeitos,
    tenantId: activeTenantId,
    rotulo: 'avisos de defeito',
    enviar: enviarDefeito,
    aoEntregar: () =>
      CONSULTAS_DA_FROTA.forEach((k) => queryClient.invalidateQueries({ queryKey: [k] })),
  });

  const limparNumeros = () => {
    setLitros('');
    setLeitura('');
    setCheio(false);
    setHoras('');
    setSaida('');
    setChegada('');
  };
  /** Lista ou QR: números já digitados eram da máquina anterior. */
  const trocarMaquina = (id: string) => {
    if (maquina && id !== maquina) {
      limparNumeros();
    } else if (!maquina && usaKm(motorizadas.find((m) => m.id === id)?.tipo_medidor)) {
      // sem máquina a tela pede horas: o que foi digitado não vira quilômetro do caminhão
      setHoras('');
      setLeitura('');
    }
    setMaquina(id);
  };
  /** Aberta pelo início do Campo, a tarefa volta para lá; aberta por esta lista, volta para a lista. */
  const sairDaTarefa = () => {
    if (temInicio && !corrigindo && modo !== 'menu' && modo === modoPedido) {
      navigate(INICIO_DO_CAMPO, { replace: true });
      return;
    }
    setModo('menu');
  };
  /** Salvou (ou desistiu de corrigir): o próximo lançamento começa do zero, sem repetir a máquina. */
  const recomecar = () => {
    limparNumeros();
    setMaquina('');
    setDia(getTodayStr());
    setCorrigindo(null);
    sairDaTarefa();
  };
  const voltar = () => (corrigindo ? recomecar() : sairDaTarefa());

  // se só há um combustível no tanque, já vem escolhido
  const comSaldo = produtos.filter((p) => p.saldo > 0);
  const unico = produtos.length === 1 ? produtos[0] : comSaldo.length === 1 ? comSaldo[0] : null;
  const produtoEfetivo = produtos.some((p) => p.id === produto) ? produto : (unico?.id ?? '');
  // idem para o lote ou pasto lembrado: encerrado ou de outra fazenda, não vale
  const [tipoLembrado, idLembrado] = destinoLembrado.split(':');
  const destino = (tipoLembrado === 'lote' ? opcoes.lotes : opcoes.pastos).some(
    (x: any) => x.id === idLembrado
  )
    ? destinoLembrado
    : '';
  const nomeDoDestino = destino
    ? (tipoLembrado === 'lote' ? opcoes.lotes : opcoes.pastos).find((x: any) => x.id === idLembrado)
        ?.nome
    : '';

  const opcoesMaquina = useMemo(() => {
    const lista = motorizadas.map((m) => ({
      id: m.id,
      rotulo: m.placa ? `${m.nome} (${m.placa})` : m.nome,
    }));
    // o QR pode abrir uma máquina de outra fazenda: ela aparece escolhida, não em branco
    return maquina && ultima?.nome && !lista.some((m) => m.id === maquina)
      ? [{ id: maquina, rotulo: ultima.nome as string }, ...lista]
      : lista;
  }, [motorizadas, maquina, ultima]);

  // as últimas usadas neste aparelho ficam a um toque
  const chaveMaquinas = `maquinas:${activeTenantId}`;
  const [usadas, setUsadas] = useState(() => lerDoCampo<string[]>(chaveMaquinas) ?? []);
  const recentes = usadas.flatMap((id) => opcoesMaquina.find((m) => m.id === id) ?? []);
  const usou = () => {
    const lista = [maquina, ...usadas.filter((id) => id !== maquina)].slice(0, MAX_RECENTES);
    setUsadas(lista);
    guardarNoCampo(chaveMaquinas, lista);
  };

  const conferirMaquinaEDia = () => {
    if (semFicha) {
      toast.error('Não achei a ficha desta máquina neste aparelho. Escolha a máquina na lista.');
      return false;
    }
    if (!dia || dia > getTodayStr()) {
      toast.error('Confira o dia: a data não pode ficar vazia nem ser futura.');
      return false;
    }
    return true;
  };

  const abastecer = async () => {
    const l = Number(litros);
    if (!conferirMaquinaEDia()) {
      return;
    }
    if (!maquina || !tanque || !produtoEfetivo || !(l > 0)) {
      toast.error('Escolha a máquina, o tanque, o combustível e os litros.');
      return;
    }
    // FRO-16: sem leitura não há custo por hora, depreciação nem plano preventivo.
    if (leitura === '') {
      toast.error(`Informe a leitura do ${emKm ? 'hodômetro' : 'horímetro'}.`);
      return;
    }
    if (Number(leitura) < 0) {
      toast.error('A leitura não pode ser negativa.');
      return;
    }
    const fazenda = maq?.fazenda_id || activeFarmId;
    if (!fazenda || !activeTenantId) {
      toast.error('Não foi possível identificar a fazenda da máquina.');
      return;
    }
    const custo = produtos.find((p) => p.id === produtoEfetivo)?.custo || 0;
    const id = corrigindo ?? novoId();
    const payload: Record<string, any> = {
      id,
      tenant_id: activeTenantId,
      fazenda_id: fazenda,
      maquina_id: maquina,
      data: dia,
      valor_medidor: Number(leitura),
      responsavel: responsavel.trim() || null,
      is_interno: true,
      fornecedor_id: null,
      numero_recibo: null,
      tanque_cheio: cheio,
      itens: [
        { produto_id: produtoEfetivo, deposito_id: tanque, quantidade: l, custo_unitario: custo },
      ],
    };
    setEnviando(true);
    try {
      const motivo = await motivoDaLeitura({
        maquinaId: maquina,
        data: payload.data,
        leitura: Number(leitura),
        maquina: maq,
      });
      if (motivo) {
        payload.leitura_motivo = motivo;
      }
      lembrar('tanque', tanque);
      lembrar('produto', produtoEfetivo);
      lembrar('responsavel', responsavel);
      const r = await salvarAbastecimento(fila.salvar, {
        id,
        rpc: 'registrar_abastecimento',
        payload,
        maquina_nome: maq?.nome || 'Máquina',
      });
      if (!r) {
        return; // vai conferir o combustível
      }
      if (r === 'guardado') {
        toast.success(
          'Sem sinal: abastecimento guardado no aparelho. Ele sobe sozinho quando o sinal voltar.'
        );
      } else if (r === 'enviado') {
        toast.success('Abastecimento registrado.');
        queryClient.invalidateQueries({ queryKey: ['fuel_logs'] });
        queryClient.invalidateQueries({ queryKey: ['campo_leitura'] });
        queryClient.invalidateQueries({ queryKey: ['frota_maquinas_opcoes'] });
      }
      usou();
      recomecar();
    } catch (err: any) {
      toast.error(`Abastecimento não registrado: ${traduzErroEstoque(err?.message)}`);
    } finally {
      setEnviando(false);
    }
  };

  // FRO-15: CNH vencida do operador cadastrado gera aviso (não bloqueia).
  const avisarCnh = (nome: string) => {
    const op = operadores.find((o) => o.nome.trim().toLowerCase() === nome.trim().toLowerCase());
    if (op?.situacao_cnh === 'VENCIDA') {
      toast(`Atenção: a CNH de ${op.nome} está vencida.`, { icon: '⚠️', duration: 8000 });
    }
  };

  const apontar = async () => {
    if (!conferirMaquinaEDia()) {
      return;
    }
    const comMedidor = emKm && saida !== '' && chegada !== '';
    if (emKm && (saida === '') !== (chegada === '')) {
      toast.error('Informe o hodômetro na saída e na chegada, ou só os quilômetros rodados.');
      return;
    }
    if (comMedidor && !(Number(chegada) > Number(saida))) {
      toast.error('O hodômetro na chegada precisa ser maior que o da saída.');
      return;
    }
    const h = comMedidor ? Number(chegada) - Number(saida) : Number(horas);
    if (!maquina || !(h > 0)) {
      toast.error(
        `Escolha a máquina e informe ${emKm ? 'os quilômetros rodados' : 'as horas trabalhadas'}.`
      );
      return;
    }
    if (!emKm && h > 24) {
      toast.error('Um dia tem no máximo 24 horas.');
      return;
    }
    const [tipoDestino, idDestino] = destino.split(':');
    if (exigeDestino(atividade) && !idDestino) {
      toast.error('Escolha o lote ou o pasto onde o trato foi feito.');
      return;
    }
    avisarCnh(responsavel);
    lembrar('responsavel', responsavel);
    lembrar('destino', destino);
    lembrar('atividade', atividade);
    const dados = {
      maquina_id: maquina,
      data: dia,
      uso: h,
      medidor_inicial: comMedidor ? Number(saida) : null,
      medidor_final: comMedidor ? Number(chegada) : null,
      atividade,
      pasto_id: tipoDestino === 'pasto' ? idDestino : null,
      lote_id: tipoDestino === 'lote' ? idDestino : null,
      operador: responsavel.trim() || null,
      observacao: null,
    };
    if (!corrigindo) {
      saveEntry(dados, {
        onSuccess: () => {
          usou();
          recomecar();
        },
      });
      return;
    }
    // o que veio do escritório tem campos que esta tela não mostra: continuam como estavam
    const guardado: any = filaUso.itens.find((i) => i.id === corrigindo)?.registro ?? {};
    setEnviando(true);
    try {
      const r = await corrigirGuardado(corrigindo, {
        ...dados,
        implemento_id: guardado.implemento_id ?? null,
        observacao: guardado.observacao ?? null,
        custo_unitario: guardado.custo_unitario ?? null,
      });
      toast.success(r === 'guardado' ? 'Sem sinal: continua guardado.' : 'Apontamento enviado.');
      recomecar();
    } catch (err: any) {
      toast.error(`Não foi enviado: ${err?.message || 'sem conexão'}`);
    } finally {
      setEnviando(false);
    }
  };

  const texto = (v: unknown) => (v === null || v === undefined ? '' : String(v));

  /** Abre o lançamento recusado no próprio formulário: dá para trocar máquina, tanque, dia, tudo. */
  const corrigirAbastecimento = (id: string) => {
    const p = fila.itens.find((i) => i.id === id)?.registro.payload;
    if (!p) {
      return;
    }
    if (p.is_interno === false || p.itens?.length !== 1) {
      setCorrigindoId(id);
      return;
    }
    limparNumeros();
    setMaquina(texto(p.maquina_id));
    setDia(texto(p.data));
    setLitros(texto(p.itens[0].quantidade));
    setLeitura(texto(p.valor_medidor));
    setCheio(!!p.tanque_cheio);
    setTanque(texto(p.itens[0].deposito_id));
    setProduto(texto(p.itens[0].produto_id));
    setResponsavel(texto(p.responsavel));
    setCorrigindo(id);
    setModo('abastecer');
  };
  const corrigirApontamento = (id: string) => {
    const r: any = filaUso.itens.find((i) => i.id === id)?.registro;
    if (!r) {
      return;
    }
    limparNumeros();
    setMaquina(texto(r.maquina_id));
    setDia(texto(r.data));
    setAtividade(texto(r.atividade));
    setHoras(texto(r.uso));
    setSaida(texto(r.medidor_inicial));
    setChegada(texto(r.medidor_final));
    setDestino(r.lote_id ? `lote:${r.lote_id}` : r.pasto_id ? `pasto:${r.pasto_id}` : '');
    setResponsavel(texto(r.operador));
    setCorrigindo(id);
    setModo('apontar');
  };
  const defeitoEmCorrecao = filaDefeito.itens.find((i) => i.id === corrigindo)?.registro ?? null;
  const corrigirDefeito = (id: string) => {
    const d = filaDefeito.itens.find((i) => i.id === id)?.registro;
    if (d) {
      setMaquina(texto(d.payload.maquina_id));
      setResponsavel(texto(d.payload.responsavel));
      setCorrigindo(id);
      setModo('defeito');
    }
  };

  const lerQr = (codigo: string) => {
    const achada = maquinaPeloCodigo(motorizadas, codigo);
    if (achada) {
      trocarMaquina(achada.id);
      toast.success(`Máquina: ${achada.nome}`);
    } else {
      toast.error(
        'Não achei essa máquina na lista deste aparelho: ela pode ser de outra fazenda, um implemento ou uma etiqueta antiga.'
      );
    }
  };

  const campoMaquina = (
    <div style={{ marginBottom: 12 }}>
      {!maquina && recentes.length > 0 && (
        <div role="group" aria-label="Últimas usadas" style={{ marginBottom: 12 }}>
          <span className="tauze-label">Últimas usadas</span>
          <div className="campo-opcoes">
            {recentes.map((m) => (
              <button key={m.id} type="button" onClick={() => trocarMaquina(m.id)}>
                {m.rotulo}
              </button>
            ))}
          </div>
        </div>
      )}
      <label style={{ display: 'block' }}>
        <span className="tauze-label">Máquina</span>
        <select
          className="tauze-input"
          style={{ minHeight: 52, fontSize: 18 }}
          value={maquina}
          onChange={(e) => trocarMaquina(e.target.value)}
        >
          <option value="">Escolha...</option>
          {opcoesMaquina.map((m) => (
            <option key={m.id} value={m.id}>
              {m.rotulo}
            </option>
          ))}
        </select>
      </label>
      {semFicha && (
        <div role="alert" style={{ marginTop: 8, color: '#b91c1c', fontWeight: 700 }}>
          A ficha desta máquina não está guardada neste aparelho. Escolha a máquina na lista ou
          tente de novo quando houver sinal.
        </div>
      )}
      {maq?.status === 'broken' && (
        <div role="alert" style={{ marginTop: 8, color: '#b91c1c', fontWeight: 700 }}>
          Esta máquina está quebrada ou foi reprovada no checklist. Não opere antes de alguém
          liberar.
        </div>
      )}
      <span style={{ display: 'block', marginTop: 8 }}>
        <LeitorCodigoBarras
          onCodigo={lerQr}
          label="Ler QR da máquina"
          title="Aponte a câmera para a etiqueta QR da máquina"
        />
      </span>
    </div>
  );

  return (
    <div className="campo" data-testid="campo-frota" {...semToqueDuplo}>
      <datalist id="campo-operadores">
        {operadores
          .filter((o) => o.ativo)
          .map((o) => (
            <option key={o.id} value={o.nome} />
          ))}
      </datalist>
      {modo === 'menu' && !temInicio ? (
        <h1>{TITULO.menu}</h1>
      ) : (
        <CabecalhoDaTarefa
          titulo={TITULO[modo]}
          onVoltar={modo === 'menu' ? () => navigate(INICIO_DO_CAMPO) : voltar}
        />
      )}
      {modo === 'menu' && (
        <>
          <PendenciasAparelho
            rotulo="abastecimento(s)"
            linhas={fila.itens.map((i) => ({
              id: i.id,
              titulo: `${i.registro.maquina_nome} · abastecimento`,
              detalhe: formatDateBR(String(i.registro.payload.data)),
              guardadoEm: i.guardadoEm,
              recusado: i.situacao === 'RECUSADO',
              motivo: i.ultimoErro,
              tentativas: i.tentativas,
            }))}
            onReenviar={(id) => (id ? fila.reenviarUm(id) : fila.enviarTudo())}
            onDescartar={fila.descartar}
            onCorrigir={corrigirAbastecimento}
          />
          <PendenciasAparelho
            rotulo="apontamento(s)"
            linhas={filaUso.itens.map((i) => ({
              id: i.id,
              titulo: `${motorizadas.find((m) => m.id === i.registro.maquina_id)?.nome || 'Máquina'} · ${String(i.registro.atividade || '')}`,
              detalhe: formatDateBR(String(i.registro.data)),
              guardadoEm: i.guardadoEm,
              recusado: i.situacao === 'RECUSADO',
              motivo: i.ultimoErro,
              tentativas: i.tentativas,
            }))}
            onReenviar={(id) => (id ? filaUso.reenviarUm(id) : filaUso.enviarTudo())}
            onDescartar={filaUso.descartar}
            onCorrigir={corrigirApontamento}
          />
          <PendenciasAparelho
            rotulo="aviso(s) de defeito"
            linhas={filaDefeito.itens.map((i) => ({
              id: i.id,
              titulo: `${i.registro.maquina_nome} · ${String(i.registro.payload.descricao || '')}`,
              detalhe: formatDateBR(String(i.registro.payload.data_inicio)),
              guardadoEm: i.guardadoEm,
              recusado: i.situacao === 'RECUSADO',
              motivo: i.ultimoErro,
              tentativas: i.tentativas,
            }))}
            onReenviar={(id) => (id ? filaDefeito.reenviarUm(id) : filaDefeito.enviarTudo())}
            onDescartar={filaDefeito.descartar}
            onCorrigir={corrigirDefeito}
          />
          <CorrigirAbastecimentoGuardado
            key={corrigindoId || 'nenhum'}
            item={fila.itens.find((i) => i.id === corrigindoId) || null}
            onClose={() => setCorrigindoId(null)}
            onSalvar={async (registro) => {
              await fila.salvar(registro);
              setCorrigindoId(null);
            }}
          />
        </>
      )}
      {modo === 'menu' && (
        <ul className="campo-tarefas">
          <li>
            <button type="button" onClick={() => setModo('abastecer')}>
              <Fuel size={24} /> Abastecer
            </button>
          </li>
          <li>
            <button type="button" onClick={() => setModo('apontar')}>
              <Timer size={24} /> Apontar uso da máquina
            </button>
          </li>
          <li>
            <button type="button" onClick={() => setModo('defeito')}>
              <TriangleAlert size={24} /> Avisar defeito ou quebra
            </button>
          </li>
          <li>
            <button
              type="button"
              onClick={() =>
                navigate(`/frota/maquina?aba=checklist${maquina ? `&maquina=${maquina}` : ''}`)
              }
            >
              <Gauge size={24} /> Checklist de saída
            </button>
          </li>
        </ul>
      )}
      {modo === 'defeito' && (
        <div className="campo-painel">
          <div className="campo-ficha">{campoMaquina}</div>
          <div className="campo-acao">
            <DefeitoCampo
              key={corrigindo || 'novo'}
              maquinaId={maquina}
              maquina={maq}
              responsavel={responsavel}
              inicial={defeitoEmCorrecao}
              onSalvar={filaDefeito.salvar}
              onSalvo={() => {
                usou();
                recomecar();
              }}
            />
          </div>
        </div>
      )}
      {modo === 'abastecer' && (
        <div className="campo-painel">
          <div className="campo-ficha">{campoMaquina}</div>
          <div className="campo-acao">
            {tanque && produtosProntos && produtos.length === 0 && (
              <div role="alert" style={{ marginBottom: 12, color: '#b91c1c', fontWeight: 700 }}>
                Não há combustível cadastrado neste tanque. Peça ao escritório para lançar a entrada
                do diesel; enquanto isso, escolha outro tanque.
              </div>
            )}
            {tanque && produtos.length > 0 && comSaldo.length === 0 && (
              <div style={{ marginBottom: 12, color: '#b45309', fontWeight: 700 }}>
                No sistema este tanque está zerado: falta lançar a entrada do diesel. Pode lançar o
                abastecimento; se for recusado, ele fica guardado para reenviar depois.
              </div>
            )}
            <label style={{ display: 'block', marginBottom: 12 }}>
              <span className="tauze-label">Litros</span>
              <CampoNumero
                casas={2}
                className="tauze-input"
                style={{ minHeight: 52, fontSize: 22 }}
                min="0"
                value={litros}
                onChange={(e) => setLitros(e.target.value)}
              />
            </label>
            <label style={{ display: 'block', marginBottom: 12 }}>
              <span className="tauze-label">
                {emKm ? 'Hodômetro (km)' : 'Horímetro (h)'}
                {leituraAtual > 0 ? `, última leitura: ${textoLeitura}` : ''}
              </span>
              <CampoNumero
                casas={1}
                className="tauze-input"
                style={{ minHeight: 52, fontSize: 22 }}
                min="0"
                value={leitura}
                onChange={(e) => setLeitura(e.target.value)}
              />
            </label>
            <label className="campo-marcar">
              <input type="checkbox" checked={cheio} onChange={(e) => setCheio(e.target.checked)} />
              Encheu o tanque?
            </label>
            <MaisDados
              resumo={[
                nomeDoDia(dia),
                tanques.find((t) => t.id === tanque)?.nome ?? 'sem tanque',
                produtos.length > 1 &&
                  (produtos.find((p) => p.id === produtoEfetivo)?.nome ?? 'sem combustível'),
                responsavel.trim(),
              ]
                .filter(Boolean)
                .join(', ')}
              abrir={
                tanquesProntos &&
                (!tanque || (produtosProntos && produtos.length > 1 && !produtoEfetivo))
              }
            >
              <DiaDoServico valor={dia} onChange={setDia} />
              <label style={{ display: 'block', marginBottom: 12 }}>
                <span className="tauze-label">Tanque</span>
                <select
                  className="tauze-input"
                  style={{ minHeight: 52, fontSize: 18 }}
                  value={tanque}
                  onChange={(e) => setTanque(e.target.value)}
                >
                  <option value="">Escolha...</option>
                  {tanques.map((t) => (
                    <option key={t.id} value={t.id}>
                      {t.nome}
                    </option>
                  ))}
                </select>
              </label>
              {produtos.length > 1 && (
                <label style={{ display: 'block', marginBottom: 12 }}>
                  <span className="tauze-label">Combustível</span>
                  <select
                    className="tauze-input"
                    style={{ minHeight: 52, fontSize: 18 }}
                    value={produtoEfetivo}
                    onChange={(e) => setProduto(e.target.value)}
                  >
                    <option value="">Escolha...</option>
                    {produtos.map((p) => (
                      <option key={p.id} value={p.id}>
                        {p.nome}
                        {p.saldo > 0 ? '' : ' (zerado no sistema)'}
                      </option>
                    ))}
                  </select>
                </label>
              )}
              <label style={{ display: 'block', marginBottom: 12 }}>
                <span className="tauze-label">Quem abasteceu</span>
                <input
                  className="tauze-input"
                  style={{ minHeight: 52, fontSize: 18 }}
                  value={responsavel}
                  onChange={(e) => setResponsavel(e.target.value)}
                />
              </label>
            </MaisDados>
          </div>
          <PeDoCampo>
            <button className="primary-btn" disabled={enviando} onClick={abastecer}>
              {enviando ? 'Salvando...' : 'Salvar'}
            </button>
          </PeDoCampo>
        </div>
      )}
      {modo === 'apontar' && (
        <div className="campo-painel">
          <div className="campo-ficha">{campoMaquina}</div>
          <div className="campo-acao">
            <div role="group" aria-label="Atividade">
              <span className="tauze-label">Atividade</span>
              <div style={{ display: 'flex', flexWrap: 'wrap', gap: 8, marginBottom: 12 }}>
                {(ATIVIDADES.includes(atividade) ? ATIVIDADES : [atividade, ...ATIVIDADES]).map(
                  (a) => (
                    <button
                      key={a}
                      className={atividade === a ? 'primary-btn' : 'glass-btn secondary'}
                      style={{ minHeight: 48, fontSize: 16, borderRadius: 10, padding: '0 14px' }}
                      onClick={() => setAtividade(a)}
                    >
                      {a}
                    </button>
                  )
                )}
              </div>
            </div>
            {emKm && (
              <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 8 }}>
                {(
                  [
                    ['Hodômetro na saída', saida, setSaida],
                    ['Hodômetro na chegada', chegada, setChegada],
                  ] as const
                ).map(([rotulo, valor, mudar]) => (
                  <label key={rotulo} style={{ display: 'block', marginBottom: 12 }}>
                    <span className="tauze-label">{rotulo}</span>
                    <CampoNumero
                      casas={1}
                      className="tauze-input"
                      style={{ minHeight: 52, fontSize: 22 }}
                      min="0"
                      placeholder={leituraAtual > 0 ? textoLeitura : ''}
                      value={valor}
                      onChange={(e) => mudar(e.target.value)}
                    />
                  </label>
                ))}
              </div>
            )}
            <label style={{ display: 'block', marginBottom: 12 }}>
              <span className="tauze-label">
                {emKm ? 'Ou só os quilômetros rodados' : 'Horas trabalhadas'}
              </span>
              <CampoNumero
                casas={1}
                className="tauze-input"
                style={{ minHeight: 52, fontSize: 22 }}
                min="0"
                disabled={emKm && saida !== '' && chegada !== ''}
                value={
                  emKm && saida !== '' && chegada !== ''
                    ? Math.max(Number(chegada) - Number(saida), 0)
                    : horas
                }
                onChange={(e) => setHoras(e.target.value)}
              />
            </label>
            <MaisDados
              resumo={[nomeDoDia(dia), nomeDoDestino, responsavel.trim()]
                .filter(Boolean)
                .join(', ')}
              abrir={
                exigeDestino(atividade) &&
                !destino &&
                opcoes.lotes.length + opcoes.pastos.length > 0
              }
            >
              <DiaDoServico valor={dia} onChange={setDia} />
              <label style={{ display: 'block', marginBottom: 12 }}>
                <span className="tauze-label">
                  Onde foi feito{exigeDestino(atividade) ? '' : ' (opcional)'}
                </span>
                <select
                  className="tauze-input"
                  style={{ minHeight: 52, fontSize: 18 }}
                  value={destino}
                  onChange={(e) => setDestino(e.target.value)}
                >
                  <option value="">Sem lote ou pasto</option>
                  <optgroup label="Lotes">
                    {opcoes.lotes.map((l: any) => (
                      <option key={l.id} value={`lote:${l.id}`}>
                        {l.nome}
                      </option>
                    ))}
                  </optgroup>
                  <optgroup label="Pastos">
                    {opcoes.pastos.map((p: any) => (
                      <option key={p.id} value={`pasto:${p.id}`}>
                        {p.nome}
                      </option>
                    ))}
                  </optgroup>
                </select>
              </label>
              <label style={{ display: 'block', marginBottom: 12 }}>
                <span className="tauze-label">Operador</span>
                <input
                  list="campo-operadores"
                  className="tauze-input"
                  style={{ minHeight: 52, fontSize: 18 }}
                  value={responsavel}
                  onChange={(e) => setResponsavel(e.target.value)}
                />
              </label>
            </MaisDados>
          </div>
          <PeDoCampo>
            <button className="primary-btn" disabled={isSaving || enviando} onClick={apontar}>
              {isSaving || enviando ? 'Salvando...' : 'Salvar'}
            </button>
          </PeDoCampo>
        </div>
      )}
    </div>
  );
};
