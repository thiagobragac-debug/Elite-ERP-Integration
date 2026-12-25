import React, { createContext, useContext, useState, useEffect } from 'react';
import { supabase } from '../lib/supabase';
import { useAuth } from './AuthContext';

interface CepeaLiveData {
  valor: string; // ex: "348,30"
  valorNum: number; // ex: 348.30
  data: string; // ex: "27/05/2026" (vinda da CEPEA)
  isoDate: string; // ex: "2026-05-27"
  capturedAt: Date;
  /** true quando a coleta está desligada e o preço é o lançado pelo próprio cliente */
  doCliente?: boolean;
}

interface CepeaContextType {
  live: CepeaLiveData | null;
  loading: boolean;
}

const CepeaContext = createContext<CepeaContextType>({ live: null, loading: true });

export const useCepea = () => useContext(CepeaContext);

const INDICATOR = 'boi_gordo_cepea';
/** A cotação muda uma vez por dia: basta reler ao voltar para o sistema depois deste tempo. */
export const RELER_COTACAO_MS = 30 * 60 * 1000;

export const CepeaProvider: React.FC<{ children: React.ReactNode }> = ({ children }) => {
  const [live, setLive] = useState<CepeaLiveData | null>(null);
  const [loading, setLoading] = useState(true);
  const { isAuthenticated } = useAuth();

  // 1. Fetch initial latest quote
  const fetchLatestQuote = async () => {
    try {
      const { data, error } = await supabase
        .from('vw_mercado_cotacoes')
        .select('*')
        .eq('indicator', INDICATOR)
        .eq('principal', true)
        .order('date', { ascending: false })
        .limit(1)
        .maybeSingle();

      if (error && error.code !== 'PGRST116') {
        throw error;
      }

      if (data) {
        setLive({
          valor: data.value.toLocaleString('pt-BR', { minimumFractionDigits: 2 }),
          valorNum: data.value,
          data: data.date.split('T')[0].split('-').reverse().join('/'),
          isoDate: data.date,
          capturedAt: new Date(data.created_at || new Date()),
          doCliente: data.origem === 'CLIENTE',
        });
      }
    } catch (err) {
      console.warn('[CepeaProvider] Erro ao buscar última cotação:', err);
    } finally {
      setLoading(false);
    }
  };

  useEffect(() => {
    // visitante não tem acesso à cotação: só consulta depois do login
    if (!isAuthenticated) {
      return;
    }
    // adiado p/ microtask: evita setState síncrono no effect
    let lidaEm = Date.now();
    queueMicrotask(() => {
      fetchLatestQuote();
    });

    // Sem atualização ao vivo de propósito: ela faz o banco se consultar várias vezes por segundo
    // enquanto houver uma tela aberta (era o maior gasto do banco em dezembro de 2026).
    const reler = () => {
      if (document.visibilityState === 'visible' && Date.now() - lidaEm >= RELER_COTACAO_MS) {
        lidaEm = Date.now();
        fetchLatestQuote();
      }
    };
    document.addEventListener('visibilitychange', reler);
    const relogio = setInterval(reler, RELER_COTACAO_MS);

    return () => {
      document.removeEventListener('visibilitychange', reler);
      clearInterval(relogio);
    };
  }, [isAuthenticated]);

  return (
    <CepeaContext.Provider value={{ live, loading: isAuthenticated && loading }}>
      {children}
    </CepeaContext.Provider>
  );
};
