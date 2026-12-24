import { useState } from 'react';
import { supabase } from '../../../../lib/supabase';
import { useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';

export const useSaaSAdminLeads = () => {
  const queryClient = useQueryClient();
  const [leadsList, setLeadsList] = useState<any[]>([]);
  const [leadsLoading, setLeadsLoading] = useState(true);

  const fetchLeads = async () => {
    try {
      setLeadsLoading(true);
      const { data, error } = await supabase
        .from('saas_leads')
        .select('*')
        .order('created_at', { ascending: false });

      if (error) {
        throw error;
      }
      setLeadsList(data || []);
      // contador de pendentes do menu
      void queryClient.invalidateQueries({ queryKey: ['saas-leads-pendentes'] });
    } catch (err) {
      console.error('Erro ao buscar Leads:', err);
    } finally {
      setLeadsLoading(false);
    }
  };

  const handleUpdateLeadStatus = async (leadId: string, newStatus: string) => {
    try {
      const { error } = await supabase
        .from('saas_leads')
        .update({ status: newStatus })
        .eq('id', leadId);

      if (error) {
        throw error;
      }
      toast.success('Status do lead atualizado!');
      await fetchLeads();
    } catch (err: any) {
      toast.error(`Erro ao atualizar status: ${err.message}`);
    }
  };

  const handleDeleteLead = async (leadId: string) => {
    try {
      const { error } = await supabase.from('saas_leads').delete().eq('id', leadId);

      if (error) {
        throw error;
      }
      toast.success('Lead removido com sucesso!');
      await fetchLeads();
    } catch (err: any) {
      toast.error(`Erro ao remover lead: ${err.message}`);
    }
  };

  return {
    leadsList,
    leadsLoading,
    fetchLeads,
    handleUpdateLeadStatus,
    handleDeleteLead,
  };
};
