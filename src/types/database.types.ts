export type Json = string | number | boolean | null | { [key: string]: Json | undefined } | Json[];

export type Database = {
  // Allows to automatically instantiate createClient with right options
  // instead of createClient<Database, { PostgrestVersion: 'XX' }>(URL, KEY)
  __InternalSupabase: {
    PostgrestVersion: '14.5';
  };
  graphql_public: {
    Tables: {
      [_ in never]: never;
    };
    Views: {
      [_ in never]: never;
    };
    Functions: {
      graphql: {
        Args: {
          extensions?: Json;
          operationName?: string;
          query?: string;
          variables?: Json;
        };
        Returns: Json;
      };
    };
    Enums: {
      [_ in never]: never;
    };
    CompositeTypes: {
      [_ in never]: never;
    };
  };
  public: {
    Tables: {
      abastecimentos: {
        Row: {
          conta_pagar_id: string | null;
          created_at: string | null;
          data: string;
          estoque_id: string | null;
          fazenda_id: string | null;
          fornecedor_id: string | null;
          id: string;
          is_interno: boolean | null;
          litros: number;
          maquina_id: string | null;
          numero_recibo: string | null;
          origem_abastecimento: string | null;
          responsavel: string | null;
          tanque_cheio: boolean | null;
          tenant_id: string | null;
          tipo_combustivel: string | null;
          valor_medidor: number | null;
          valor_total: number | null;
        };
        ComputedFields: never;
        Insert: {
          conta_pagar_id?: string | null;
          created_at?: string | null;
          data?: string;
          estoque_id?: string | null;
          fazenda_id?: string | null;
          fornecedor_id?: string | null;
          id?: string;
          is_interno?: boolean | null;
          litros: number;
          maquina_id?: string | null;
          numero_recibo?: string | null;
          origem_abastecimento?: string | null;
          responsavel?: string | null;
          tanque_cheio?: boolean | null;
          tenant_id?: string | null;
          tipo_combustivel?: string | null;
          valor_medidor?: number | null;
          valor_total?: number | null;
        };
        Update: {
          conta_pagar_id?: string | null;
          created_at?: string | null;
          data?: string;
          estoque_id?: string | null;
          fazenda_id?: string | null;
          fornecedor_id?: string | null;
          id?: string;
          is_interno?: boolean | null;
          litros?: number;
          maquina_id?: string | null;
          numero_recibo?: string | null;
          origem_abastecimento?: string | null;
          responsavel?: string | null;
          tanque_cheio?: boolean | null;
          tenant_id?: string | null;
          tipo_combustivel?: string | null;
          valor_medidor?: number | null;
          valor_total?: number | null;
        };
        Relationships: [
          {
            foreignKeyName: 'abastecimentos_conta_pagar_id_fkey';
            columns: ['conta_pagar_id'];
            isOneToOne: false;
            referencedRelation: 'contas_pagar';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'abastecimentos_estoque_id_fkey';
            columns: ['estoque_id'];
            isOneToOne: false;
            referencedRelation: 'produtos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'abastecimentos_estoque_id_fkey';
            columns: ['estoque_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_abc_curve';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'abastecimentos_estoque_id_fkey';
            columns: ['estoque_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_rupture_risk';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'abastecimentos_estoque_id_fkey';
            columns: ['estoque_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_turnover';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'abastecimentos_estoque_id_fkey';
            columns: ['estoque_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_valuation_summary';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'abastecimentos_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'abastecimentos_fornecedor_id_fkey';
            columns: ['fornecedor_id'];
            isOneToOne: false;
            referencedRelation: 'parceiros';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'abastecimentos_maquina_id_fkey';
            columns: ['maquina_id'];
            isOneToOne: false;
            referencedRelation: 'maquinas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'abastecimentos_maquina_id_fkey';
            columns: ['maquina_id'];
            isOneToOne: false;
            referencedRelation: 'vw_frota_custo_maquina';
            referencedColumns: ['maquina_id'];
          },
          {
            foreignKeyName: 'abastecimentos_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      adiantamentos: {
        Row: {
          barter_id: string | null;
          cancelado_motivo: string | null;
          conta_bancaria_id: string | null;
          contrato_id: string | null;
          created_at: string;
          created_by: string | null;
          data: string;
          descricao: string | null;
          fazenda_id: string | null;
          id: string;
          movimento_id: string | null;
          origem: string;
          parceiro_id: string;
          status: string;
          tenant_id: string;
          tipo: string;
          valor: number;
          valor_utilizado: number;
        };
        ComputedFields: never;
        Insert: {
          barter_id?: string | null;
          cancelado_motivo?: string | null;
          conta_bancaria_id?: string | null;
          contrato_id?: string | null;
          created_at?: string;
          created_by?: string | null;
          data?: string;
          descricao?: string | null;
          fazenda_id?: string | null;
          id?: string;
          movimento_id?: string | null;
          origem?: string;
          parceiro_id: string;
          status?: string;
          tenant_id: string;
          tipo: string;
          valor: number;
          valor_utilizado?: number;
        };
        Update: {
          barter_id?: string | null;
          cancelado_motivo?: string | null;
          conta_bancaria_id?: string | null;
          contrato_id?: string | null;
          created_at?: string;
          created_by?: string | null;
          data?: string;
          descricao?: string | null;
          fazenda_id?: string | null;
          id?: string;
          movimento_id?: string | null;
          origem?: string;
          parceiro_id?: string;
          status?: string;
          tenant_id?: string;
          tipo?: string;
          valor?: number;
          valor_utilizado?: number;
        };
        Relationships: [
          {
            foreignKeyName: 'adiantamentos_barter_id_fkey';
            columns: ['barter_id'];
            isOneToOne: false;
            referencedRelation: 'contratos_barter';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'adiantamentos_conta_bancaria_id_fkey';
            columns: ['conta_bancaria_id'];
            isOneToOne: false;
            referencedRelation: 'contas_bancarias';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'adiantamentos_contrato_id_fkey';
            columns: ['contrato_id'];
            isOneToOne: false;
            referencedRelation: 'contratos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'adiantamentos_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'adiantamentos_movimento_id_fkey';
            columns: ['movimento_id'];
            isOneToOne: false;
            referencedRelation: 'movimentos_bancarios';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'adiantamentos_parceiro_id_fkey';
            columns: ['parceiro_id'];
            isOneToOne: false;
            referencedRelation: 'parceiros';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'adiantamentos_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      adiantamentos_compensacoes: {
        Row: {
          adiantamento_id: string;
          created_at: string;
          created_by: string | null;
          data: string;
          estornada: boolean;
          estornada_motivo: string | null;
          id: string;
          quitou_titulo: boolean;
          tenant_id: string;
          titulo_id: string;
          titulo_tipo: string;
          valor: number;
        };
        ComputedFields: never;
        Insert: {
          adiantamento_id: string;
          created_at?: string;
          created_by?: string | null;
          data?: string;
          estornada?: boolean;
          estornada_motivo?: string | null;
          id?: string;
          quitou_titulo?: boolean;
          tenant_id: string;
          titulo_id: string;
          titulo_tipo: string;
          valor: number;
        };
        Update: {
          adiantamento_id?: string;
          created_at?: string;
          created_by?: string | null;
          data?: string;
          estornada?: boolean;
          estornada_motivo?: string | null;
          id?: string;
          quitou_titulo?: boolean;
          tenant_id?: string;
          titulo_id?: string;
          titulo_tipo?: string;
          valor?: number;
        };
        Relationships: [
          {
            foreignKeyName: 'adiantamentos_compensacoes_adiantamento_id_fkey';
            columns: ['adiantamento_id'];
            isOneToOne: false;
            referencedRelation: 'adiantamentos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'adiantamentos_compensacoes_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      animais: {
        Row: {
          aptidao_id: string | null;
          baixa_causa: string | null;
          baixa_data: string | null;
          baixa_motivo: string | null;
          baixa_tipo: string | null;
          brinco: string;
          brinco_eletronico: string | null;
          castrado: boolean;
          categoria: string | null;
          categoria_manual: boolean;
          created_at: string | null;
          data_nascimento: string | null;
          data_nascimento_estimada: boolean;
          data_ultima_pesagem: string | null;
          deleted_at: string | null;
          especie_id: string | null;
          fase_atual: string | null;
          fazenda_id: string | null;
          finalidade: string | null;
          id: string;
          lote_compra_id: string | null;
          lote_id: string | null;
          mae_brinco: string | null;
          nome: string | null;
          observacao: string | null;
          origem: string | null;
          pai_brinco: string | null;
          pasto_id: string | null;
          pelagem: string | null;
          peso_atual: number | null;
          peso_inicial: number | null;
          peso_objetivo: number | null;
          peso_origem_kg: number | null;
          raca: string | null;
          romaneio_id: string | null;
          sanidade_ok: boolean | null;
          sexo: string | null;
          status: string | null;
          tenant_id: string | null;
          tipo_concepcao: string | null;
          tipo_parto: string | null;
          updated_at: string | null;
          valor_compra: number | null;
          valor_venda: number | null;
        };
        ComputedFields: never;
        Insert: {
          aptidao_id?: string | null;
          baixa_causa?: string | null;
          baixa_data?: string | null;
          baixa_motivo?: string | null;
          baixa_tipo?: string | null;
          brinco: string;
          brinco_eletronico?: string | null;
          castrado?: boolean;
          categoria?: string | null;
          categoria_manual?: boolean;
          created_at?: string | null;
          data_nascimento?: string | null;
          data_nascimento_estimada?: boolean;
          data_ultima_pesagem?: string | null;
          deleted_at?: string | null;
          especie_id?: string | null;
          fase_atual?: string | null;
          fazenda_id?: string | null;
          finalidade?: string | null;
          id?: string;
          lote_compra_id?: string | null;
          lote_id?: string | null;
          mae_brinco?: string | null;
          nome?: string | null;
          observacao?: string | null;
          origem?: string | null;
          pai_brinco?: string | null;
          pasto_id?: string | null;
          pelagem?: string | null;
          peso_atual?: number | null;
          peso_inicial?: number | null;
          peso_objetivo?: number | null;
          peso_origem_kg?: number | null;
          raca?: string | null;
          romaneio_id?: string | null;
          sanidade_ok?: boolean | null;
          sexo?: string | null;
          status?: string | null;
          tenant_id?: string | null;
          tipo_concepcao?: string | null;
          tipo_parto?: string | null;
          updated_at?: string | null;
          valor_compra?: number | null;
          valor_venda?: number | null;
        };
        Update: {
          aptidao_id?: string | null;
          baixa_causa?: string | null;
          baixa_data?: string | null;
          baixa_motivo?: string | null;
          baixa_tipo?: string | null;
          brinco?: string;
          brinco_eletronico?: string | null;
          castrado?: boolean;
          categoria?: string | null;
          categoria_manual?: boolean;
          created_at?: string | null;
          data_nascimento?: string | null;
          data_nascimento_estimada?: boolean;
          data_ultima_pesagem?: string | null;
          deleted_at?: string | null;
          especie_id?: string | null;
          fase_atual?: string | null;
          fazenda_id?: string | null;
          finalidade?: string | null;
          id?: string;
          lote_compra_id?: string | null;
          lote_id?: string | null;
          mae_brinco?: string | null;
          nome?: string | null;
          observacao?: string | null;
          origem?: string | null;
          pai_brinco?: string | null;
          pasto_id?: string | null;
          pelagem?: string | null;
          peso_atual?: number | null;
          peso_inicial?: number | null;
          peso_objetivo?: number | null;
          peso_origem_kg?: number | null;
          raca?: string | null;
          romaneio_id?: string | null;
          sanidade_ok?: boolean | null;
          sexo?: string | null;
          status?: string | null;
          tenant_id?: string | null;
          tipo_concepcao?: string | null;
          tipo_parto?: string | null;
          updated_at?: string | null;
          valor_compra?: number | null;
          valor_venda?: number | null;
        };
        Relationships: [
          {
            foreignKeyName: 'animais_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'animais_lote_compra_id_fkey';
            columns: ['lote_compra_id'];
            isOneToOne: false;
            referencedRelation: 'lotes_compra';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'animais_lote_id_fkey';
            columns: ['lote_id'];
            isOneToOne: false;
            referencedRelation: 'lotes';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'animais_lote_id_fkey';
            columns: ['lote_id'];
            isOneToOne: false;
            referencedRelation: 'vw_lotes_simulador';
            referencedColumns: ['lote_id'];
          },
          {
            foreignKeyName: 'animais_pasto_id_fkey';
            columns: ['pasto_id'];
            isOneToOne: false;
            referencedRelation: 'pastos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'animais_romaneio_id_fkey';
            columns: ['romaneio_id'];
            isOneToOne: false;
            referencedRelation: 'romaneios';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'animais_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      approval_queue: {
        Row: {
          amount: number | null;
          approved_at: string | null;
          approved_by: string | null;
          created_at: string | null;
          current_stage: number | null;
          description: string | null;
          farm_id: string | null;
          id: string;
          reference_id: string | null;
          reference_table: string | null;
          rejected_reason: string | null;
          requester: string | null;
          status: string | null;
          tenant_id: string | null;
          total_stages: number | null;
          type: string;
          updated_at: string | null;
        };
        ComputedFields: never;
        Insert: {
          amount?: number | null;
          approved_at?: string | null;
          approved_by?: string | null;
          created_at?: string | null;
          current_stage?: number | null;
          description?: string | null;
          farm_id?: string | null;
          id?: string;
          reference_id?: string | null;
          reference_table?: string | null;
          rejected_reason?: string | null;
          requester?: string | null;
          status?: string | null;
          tenant_id?: string | null;
          total_stages?: number | null;
          type: string;
          updated_at?: string | null;
        };
        Update: {
          amount?: number | null;
          approved_at?: string | null;
          approved_by?: string | null;
          created_at?: string | null;
          current_stage?: number | null;
          description?: string | null;
          farm_id?: string | null;
          id?: string;
          reference_id?: string | null;
          reference_table?: string | null;
          rejected_reason?: string | null;
          requester?: string | null;
          status?: string | null;
          tenant_id?: string | null;
          total_stages?: number | null;
          type?: string;
          updated_at?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'approval_queue_farm_id_fkey';
            columns: ['farm_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'approval_queue_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      approval_rules: {
        Row: {
          active: boolean | null;
          approvers: NonNullable<Json>;
          condition_label: string | null;
          created_at: string | null;
          id: string;
          max_amount: number | null;
          min_amount: number;
          module: string;
          stages: number;
          tenant_id: string | null;
          updated_at: string | null;
        };
        ComputedFields: never;
        Insert: {
          active?: boolean | null;
          approvers?: NonNullable<Json>;
          condition_label?: string | null;
          created_at?: string | null;
          id?: string;
          max_amount?: number | null;
          min_amount?: number;
          module: string;
          stages?: number;
          tenant_id?: string | null;
          updated_at?: string | null;
        };
        Update: {
          active?: boolean | null;
          approvers?: NonNullable<Json>;
          condition_label?: string | null;
          created_at?: string | null;
          id?: string;
          max_amount?: number | null;
          min_amount?: number;
          module?: string;
          stages?: number;
          tenant_id?: string | null;
          updated_at?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'approval_rules_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      audit_logs: {
        Row: {
          action: string;
          created_at: string | null;
          description: string | null;
          entity: string | null;
          entity_id: string | null;
          id: string;
          new_data: Json | null;
          old_data: Json | null;
          record_id: string | null;
          table_name: string | null;
          tenant_id: string | null;
          user_email: string | null;
          user_id: string | null;
        };
        ComputedFields: never;
        Insert: {
          action: string;
          created_at?: string | null;
          description?: string | null;
          entity?: string | null;
          entity_id?: string | null;
          id?: string;
          new_data?: Json | null;
          old_data?: Json | null;
          record_id?: string | null;
          table_name?: string | null;
          tenant_id?: string | null;
          user_email?: string | null;
          user_id?: string | null;
        };
        Update: {
          action?: string;
          created_at?: string | null;
          description?: string | null;
          entity?: string | null;
          entity_id?: string | null;
          id?: string;
          new_data?: Json | null;
          old_data?: Json | null;
          record_id?: string | null;
          table_name?: string | null;
          tenant_id?: string | null;
          user_email?: string | null;
          user_id?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'audit_logs_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      auditoria_itens: {
        Row: {
          auditoria_id: string | null;
          created_at: string | null;
          custo_divergencia: number | null;
          data_validade: string | null;
          divergencia: number | null;
          id: string;
          lote: string | null;
          produto_id: string | null;
          quantidade_encontrada: number | null;
          quantidade_sistema: number | null;
          tenant_id: string | null;
          updated_at: string | null;
        };
        ComputedFields: never;
        Insert: {
          auditoria_id?: string | null;
          created_at?: string | null;
          custo_divergencia?: number | null;
          data_validade?: string | null;
          divergencia?: number | null;
          id?: string;
          lote?: string | null;
          produto_id?: string | null;
          quantidade_encontrada?: number | null;
          quantidade_sistema?: number | null;
          tenant_id?: string | null;
          updated_at?: string | null;
        };
        Update: {
          auditoria_id?: string | null;
          created_at?: string | null;
          custo_divergencia?: number | null;
          data_validade?: string | null;
          divergencia?: number | null;
          id?: string;
          lote?: string | null;
          produto_id?: string | null;
          quantidade_encontrada?: number | null;
          quantidade_sistema?: number | null;
          tenant_id?: string | null;
          updated_at?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'auditoria_itens_auditoria_id_fkey';
            columns: ['auditoria_id'];
            isOneToOne: false;
            referencedRelation: 'auditorias_estoque';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'auditoria_itens_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'produtos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'auditoria_itens_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_abc_curve';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'auditoria_itens_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_rupture_risk';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'auditoria_itens_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_turnover';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'auditoria_itens_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_valuation_summary';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'auditoria_itens_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      auditorias_estoque: {
        Row: {
          accuracy: number | null;
          ajuste_automatico: boolean | null;
          categoria: string | null;
          contagem_cega: boolean | null;
          created_at: string | null;
          custo_divergencia: number | null;
          custo_perdas: number | null;
          custo_sobras: number | null;
          data: string | null;
          deposito_id: string | null;
          fazenda_id: string | null;
          id: string;
          items_count: number | null;
          motivo: string | null;
          responsavel: string | null;
          status: string | null;
          tenant_id: string | null;
          titulo: string;
          travar_deposito: boolean;
        };
        ComputedFields: never;
        Insert: {
          accuracy?: number | null;
          ajuste_automatico?: boolean | null;
          categoria?: string | null;
          contagem_cega?: boolean | null;
          created_at?: string | null;
          custo_divergencia?: number | null;
          custo_perdas?: number | null;
          custo_sobras?: number | null;
          data?: string | null;
          deposito_id?: string | null;
          fazenda_id?: string | null;
          id?: string;
          items_count?: number | null;
          motivo?: string | null;
          responsavel?: string | null;
          status?: string | null;
          tenant_id?: string | null;
          titulo: string;
          travar_deposito?: boolean;
        };
        Update: {
          accuracy?: number | null;
          ajuste_automatico?: boolean | null;
          categoria?: string | null;
          contagem_cega?: boolean | null;
          created_at?: string | null;
          custo_divergencia?: number | null;
          custo_perdas?: number | null;
          custo_sobras?: number | null;
          data?: string | null;
          deposito_id?: string | null;
          fazenda_id?: string | null;
          id?: string;
          items_count?: number | null;
          motivo?: string | null;
          responsavel?: string | null;
          status?: string | null;
          tenant_id?: string | null;
          titulo?: string;
          travar_deposito?: boolean;
        };
        Relationships: [
          {
            foreignKeyName: 'auditorias_estoque_deposito_id_fkey';
            columns: ['deposito_id'];
            isOneToOne: false;
            referencedRelation: 'depositos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'auditorias_estoque_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'auditorias_estoque_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      banned_ips: {
        Row: {
          created_at: string | null;
          id: string;
          ip_address: unknown;
          reason: string | null;
          tenant_id: string;
        };
        ComputedFields: never;
        Insert: {
          created_at?: string | null;
          id?: string;
          ip_address: unknown;
          reason?: string | null;
          tenant_id: string;
        };
        Update: {
          created_at?: string | null;
          id?: string;
          ip_address?: unknown;
          reason?: string | null;
          tenant_id?: string;
        };
        Relationships: [
          {
            foreignKeyName: 'banned_ips_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      calendario_sanitario: {
        Row: {
          ativo: boolean;
          categoria: string | null;
          created_at: string;
          id: string;
          idade_max_meses: number | null;
          idade_min_meses: number;
          intervalo_dias: number | null;
          nome: string;
          obrigatoria: boolean;
          observacao: string | null;
          sexo: string | null;
          tenant_id: string;
          titulo_busca: string;
        };
        ComputedFields: never;
        Insert: {
          ativo?: boolean;
          categoria?: string | null;
          created_at?: string;
          id?: string;
          idade_max_meses?: number | null;
          idade_min_meses?: number;
          intervalo_dias?: number | null;
          nome: string;
          obrigatoria?: boolean;
          observacao?: string | null;
          sexo?: string | null;
          tenant_id: string;
          titulo_busca: string;
        };
        Update: {
          ativo?: boolean;
          categoria?: string | null;
          created_at?: string;
          id?: string;
          idade_max_meses?: number | null;
          idade_min_meses?: number;
          intervalo_dias?: number | null;
          nome?: string;
          obrigatoria?: boolean;
          observacao?: string | null;
          sexo?: string | null;
          tenant_id?: string;
          titulo_busca?: string;
        };
        Relationships: [
          {
            foreignKeyName: 'calendario_sanitario_tenant_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      cargos: {
        Row: {
          created_at: string | null;
          descricao: string | null;
          id: string;
          is_active: boolean | null;
          nome: string;
          tenant_id: string;
        };
        ComputedFields: never;
        Insert: {
          created_at?: string | null;
          descricao?: string | null;
          id?: string;
          is_active?: boolean | null;
          nome: string;
          tenant_id: string;
        };
        Update: {
          created_at?: string | null;
          descricao?: string | null;
          id?: string;
          is_active?: boolean | null;
          nome?: string;
          tenant_id?: string;
        };
        Relationships: [
          {
            foreignKeyName: 'cargos_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      categorias_sistema: {
        Row: {
          categoria_financeira_id: string | null;
          cor: string | null;
          created_at: string | null;
          id: string;
          is_active: boolean | null;
          is_custeio_rateio: boolean | null;
          is_system: boolean | null;
          modulo: string;
          modulo_vinculado: string | null;
          nome: string;
          parent_id: string | null;
          tenant_id: string;
          tipo_item: string | null;
          updated_at: string | null;
        };
        ComputedFields: never;
        Insert: {
          categoria_financeira_id?: string | null;
          cor?: string | null;
          created_at?: string | null;
          id?: string;
          is_active?: boolean | null;
          is_custeio_rateio?: boolean | null;
          is_system?: boolean | null;
          modulo: string;
          modulo_vinculado?: string | null;
          nome: string;
          parent_id?: string | null;
          tenant_id: string;
          tipo_item?: string | null;
          updated_at?: string | null;
        };
        Update: {
          categoria_financeira_id?: string | null;
          cor?: string | null;
          created_at?: string | null;
          id?: string;
          is_active?: boolean | null;
          is_custeio_rateio?: boolean | null;
          is_system?: boolean | null;
          modulo?: string;
          modulo_vinculado?: string | null;
          nome?: string;
          parent_id?: string | null;
          tenant_id?: string;
          tipo_item?: string | null;
          updated_at?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'categorias_sistema_categoria_financeira_id_fkey';
            columns: ['categoria_financeira_id'];
            isOneToOne: false;
            referencedRelation: 'categorias_sistema';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'categorias_sistema_parent_id_fkey';
            columns: ['parent_id'];
            isOneToOne: false;
            referencedRelation: 'categorias_sistema';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'categorias_sistema_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      certificados_digitais: {
        Row: {
          cnpj_cpf: string;
          company_id: string;
          created_at: string;
          data_vencimento: string;
          id: string;
          pfx_base64: string;
          senha: string;
          senha_cifrada: string | null;
          tenant_id: string;
          titular: string;
          updated_at: string;
        };
        ComputedFields: never;
        Insert: {
          cnpj_cpf: string;
          company_id: string;
          created_at?: string;
          data_vencimento: string;
          id?: string;
          pfx_base64: string;
          senha: string;
          senha_cifrada?: string | null;
          tenant_id: string;
          titular: string;
          updated_at?: string;
        };
        Update: {
          cnpj_cpf?: string;
          company_id?: string;
          created_at?: string;
          data_vencimento?: string;
          id?: string;
          pfx_base64?: string;
          senha?: string;
          senha_cifrada?: string | null;
          tenant_id?: string;
          titular?: string;
          updated_at?: string;
        };
        Relationships: [
          {
            foreignKeyName: 'certificados_digitais_company_id_fkey';
            columns: ['company_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'certificados_digitais_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      clientes: {
        Row: {
          created_at: string | null;
          documento: string | null;
          email: string | null;
          id: string;
          nome: string;
          telefone: string | null;
          tenant_id: string | null;
        };
        ComputedFields: never;
        Insert: {
          created_at?: string | null;
          documento?: string | null;
          email?: string | null;
          id?: string;
          nome: string;
          telefone?: string | null;
          tenant_id?: string | null;
        };
        Update: {
          created_at?: string | null;
          documento?: string | null;
          email?: string | null;
          id?: string;
          nome?: string;
          telefone?: string | null;
          tenant_id?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'clientes_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      conciliacoes: {
        Row: {
          conta_bancaria_id: string | null;
          created_at: string | null;
          data_importacao: string | null;
          fazenda_id: string | null;
          id: string;
          periodo_fim: string | null;
          periodo_inicio: string | null;
          status: string | null;
          tenant_id: string | null;
        };
        ComputedFields: never;
        Insert: {
          conta_bancaria_id?: string | null;
          created_at?: string | null;
          data_importacao?: string | null;
          fazenda_id?: string | null;
          id?: string;
          periodo_fim?: string | null;
          periodo_inicio?: string | null;
          status?: string | null;
          tenant_id?: string | null;
        };
        Update: {
          conta_bancaria_id?: string | null;
          created_at?: string | null;
          data_importacao?: string | null;
          fazenda_id?: string | null;
          id?: string;
          periodo_fim?: string | null;
          periodo_inicio?: string | null;
          status?: string | null;
          tenant_id?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'conciliacoes_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'conciliacoes_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      confinamento: {
        Row: {
          aptidao_id: string | null;
          arrobas_produzidas: number | null;
          capacidade_animais: number | null;
          categoria: string | null;
          created_at: string | null;
          custo_total_ciclo: number | null;
          data_fim: string | null;
          data_inicio: string;
          deleted_at: string | null;
          destino: string | null;
          dof_alvo: number | null;
          dof_real: number | null;
          especie_id: string | null;
          fazenda_id: string | null;
          gmd_projetado: number | null;
          gmd_realizado: number | null;
          gta: string | null;
          id: string;
          lote_id: string | null;
          nome_curral: string;
          observacoes: string | null;
          peso_entrada: number | null;
          peso_final: number | null;
          status: string;
          tenant_id: string | null;
        };
        ComputedFields: never;
        Insert: {
          aptidao_id?: string | null;
          arrobas_produzidas?: number | null;
          capacidade_animais?: number | null;
          categoria?: string | null;
          created_at?: string | null;
          custo_total_ciclo?: number | null;
          data_fim?: string | null;
          data_inicio?: string;
          deleted_at?: string | null;
          destino?: string | null;
          dof_alvo?: number | null;
          dof_real?: number | null;
          especie_id?: string | null;
          fazenda_id?: string | null;
          gmd_projetado?: number | null;
          gmd_realizado?: number | null;
          gta?: string | null;
          id?: string;
          lote_id?: string | null;
          nome_curral: string;
          observacoes?: string | null;
          peso_entrada?: number | null;
          peso_final?: number | null;
          status?: string;
          tenant_id?: string | null;
        };
        Update: {
          aptidao_id?: string | null;
          arrobas_produzidas?: number | null;
          capacidade_animais?: number | null;
          categoria?: string | null;
          created_at?: string | null;
          custo_total_ciclo?: number | null;
          data_fim?: string | null;
          data_inicio?: string;
          deleted_at?: string | null;
          destino?: string | null;
          dof_alvo?: number | null;
          dof_real?: number | null;
          especie_id?: string | null;
          fazenda_id?: string | null;
          gmd_projetado?: number | null;
          gmd_realizado?: number | null;
          gta?: string | null;
          id?: string;
          lote_id?: string | null;
          nome_curral?: string;
          observacoes?: string | null;
          peso_entrada?: number | null;
          peso_final?: number | null;
          status?: string;
          tenant_id?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'confinamento_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'confinamento_lote_id_fkey';
            columns: ['lote_id'];
            isOneToOne: false;
            referencedRelation: 'lotes';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'confinamento_lote_id_fkey';
            columns: ['lote_id'];
            isOneToOne: false;
            referencedRelation: 'vw_lotes_simulador';
            referencedColumns: ['lote_id'];
          },
          {
            foreignKeyName: 'confinamento_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      contas_bancarias: {
        Row: {
          agencia: string | null;
          banco: string;
          benchmark_rendimento: number | null;
          codigo_banco: string | null;
          conta: string | null;
          created_at: string | null;
          descricao: string | null;
          fazenda_id: string | null;
          id: string;
          is_global: boolean | null;
          limite_credito: number;
          saldo_atual: number | null;
          tenant_id: string | null;
          tipo: string | null;
          unidade_id: string | null;
        };
        ComputedFields: never;
        Insert: {
          agencia?: string | null;
          banco: string;
          benchmark_rendimento?: number | null;
          codigo_banco?: string | null;
          conta?: string | null;
          created_at?: string | null;
          descricao?: string | null;
          fazenda_id?: string | null;
          id?: string;
          is_global?: boolean | null;
          limite_credito?: number;
          saldo_atual?: number | null;
          tenant_id?: string | null;
          tipo?: string | null;
          unidade_id?: string | null;
        };
        Update: {
          agencia?: string | null;
          banco?: string;
          benchmark_rendimento?: number | null;
          codigo_banco?: string | null;
          conta?: string | null;
          created_at?: string | null;
          descricao?: string | null;
          fazenda_id?: string | null;
          id?: string;
          is_global?: boolean | null;
          limite_credito?: number;
          saldo_atual?: number | null;
          tenant_id?: string | null;
          tipo?: string | null;
          unidade_id?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'contas_bancarias_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'contas_bancarias_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'contas_bancarias_unidade_id_fkey';
            columns: ['unidade_id'];
            isOneToOne: false;
            referencedRelation: 'unidades';
            referencedColumns: ['id'];
          },
        ];
      };
      contas_pagar: {
        Row: {
          categoria_id: string | null;
          centro_custo: string | null;
          compra_id: string | null;
          conta_bancaria_id: string | null;
          created_at: string | null;
          data_emissao: string | null;
          data_pagamento: string | null;
          data_vencimento: string;
          desconto: number;
          descricao: string | null;
          documento: string | null;
          fazenda_id: string | null;
          financiamento_id: string | null;
          fornecedor_id: string | null;
          grupo_parcelas: string | null;
          id: string;
          juros_multa: number;
          lote_id: string | null;
          metodo_pagamento: string | null;
          nota_entrada_id: string | null;
          parcela_num: number | null;
          parcela_total: number | null;
          status: string | null;
          tenant_id: string | null;
          tipo_retencao: string | null;
          valor_baixado: number | null;
          valor_total: number;
        };
        ComputedFields: never;
        Insert: {
          categoria_id?: string | null;
          centro_custo?: string | null;
          compra_id?: string | null;
          conta_bancaria_id?: string | null;
          created_at?: string | null;
          data_emissao?: string | null;
          data_pagamento?: string | null;
          data_vencimento: string;
          desconto?: number;
          descricao?: string | null;
          documento?: string | null;
          fazenda_id?: string | null;
          financiamento_id?: string | null;
          fornecedor_id?: string | null;
          grupo_parcelas?: string | null;
          id?: string;
          juros_multa?: number;
          lote_id?: string | null;
          metodo_pagamento?: string | null;
          nota_entrada_id?: string | null;
          parcela_num?: number | null;
          parcela_total?: number | null;
          status?: string | null;
          tenant_id?: string | null;
          tipo_retencao?: string | null;
          valor_baixado?: number | null;
          valor_total: number;
        };
        Update: {
          categoria_id?: string | null;
          centro_custo?: string | null;
          compra_id?: string | null;
          conta_bancaria_id?: string | null;
          created_at?: string | null;
          data_emissao?: string | null;
          data_pagamento?: string | null;
          data_vencimento?: string;
          desconto?: number;
          descricao?: string | null;
          documento?: string | null;
          fazenda_id?: string | null;
          financiamento_id?: string | null;
          fornecedor_id?: string | null;
          grupo_parcelas?: string | null;
          id?: string;
          juros_multa?: number;
          lote_id?: string | null;
          metodo_pagamento?: string | null;
          nota_entrada_id?: string | null;
          parcela_num?: number | null;
          parcela_total?: number | null;
          status?: string | null;
          tenant_id?: string | null;
          tipo_retencao?: string | null;
          valor_baixado?: number | null;
          valor_total?: number;
        };
        Relationships: [
          {
            foreignKeyName: 'contas_pagar_categoria_id_fkey';
            columns: ['categoria_id'];
            isOneToOne: false;
            referencedRelation: 'categorias_sistema';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'contas_pagar_compra_id_fkey';
            columns: ['compra_id'];
            isOneToOne: false;
            referencedRelation: 'lotes_compra';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'contas_pagar_conta_bancaria_id_fkey';
            columns: ['conta_bancaria_id'];
            isOneToOne: false;
            referencedRelation: 'contas_bancarias';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'contas_pagar_financiamento_id_fkey';
            columns: ['financiamento_id'];
            isOneToOne: false;
            referencedRelation: 'financiamentos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'contas_pagar_lote_id_fkey';
            columns: ['lote_id'];
            isOneToOne: false;
            referencedRelation: 'lotes';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'contas_pagar_lote_id_fkey';
            columns: ['lote_id'];
            isOneToOne: false;
            referencedRelation: 'vw_lotes_simulador';
            referencedColumns: ['lote_id'];
          },
          {
            foreignKeyName: 'contas_pagar_nota_entrada_id_fkey';
            columns: ['nota_entrada_id'];
            isOneToOne: false;
            referencedRelation: 'notas_entrada';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'contas_pagar_nota_entrada_id_fkey';
            columns: ['nota_entrada_id'];
            isOneToOne: false;
            referencedRelation: 'vw_creditos_fiscais_compras';
            referencedColumns: ['nota_id'];
          },
          {
            foreignKeyName: 'fk_contas_pagar_fornecedor';
            columns: ['fornecedor_id'];
            isOneToOne: false;
            referencedRelation: 'parceiros';
            referencedColumns: ['id'];
          },
        ];
      };
      contas_receber: {
        Row: {
          categoria_id: string | null;
          centro_custo: string | null;
          cliente_id: string | null;
          conta_bancaria_id: string | null;
          created_at: string | null;
          data_emissao: string | null;
          data_recebimento: string | null;
          data_vencimento: string;
          desconto: number;
          descricao: string | null;
          documento: string | null;
          fazenda_id: string | null;
          grupo_parcelas: string | null;
          id: string;
          juros_multa: number;
          lote_id: string | null;
          metodo_recebimento: string | null;
          nota_saida_id: string | null;
          parcela_num: number | null;
          parcela_total: number | null;
          romaneio_id: string | null;
          status: string | null;
          tenant_id: string | null;
          valor_baixado: number | null;
          valor_total: number;
        };
        ComputedFields: never;
        Insert: {
          categoria_id?: string | null;
          centro_custo?: string | null;
          cliente_id?: string | null;
          conta_bancaria_id?: string | null;
          created_at?: string | null;
          data_emissao?: string | null;
          data_recebimento?: string | null;
          data_vencimento: string;
          desconto?: number;
          descricao?: string | null;
          documento?: string | null;
          fazenda_id?: string | null;
          grupo_parcelas?: string | null;
          id?: string;
          juros_multa?: number;
          lote_id?: string | null;
          metodo_recebimento?: string | null;
          nota_saida_id?: string | null;
          parcela_num?: number | null;
          parcela_total?: number | null;
          romaneio_id?: string | null;
          status?: string | null;
          tenant_id?: string | null;
          valor_baixado?: number | null;
          valor_total: number;
        };
        Update: {
          categoria_id?: string | null;
          centro_custo?: string | null;
          cliente_id?: string | null;
          conta_bancaria_id?: string | null;
          created_at?: string | null;
          data_emissao?: string | null;
          data_recebimento?: string | null;
          data_vencimento?: string;
          desconto?: number;
          descricao?: string | null;
          documento?: string | null;
          fazenda_id?: string | null;
          grupo_parcelas?: string | null;
          id?: string;
          juros_multa?: number;
          lote_id?: string | null;
          metodo_recebimento?: string | null;
          nota_saida_id?: string | null;
          parcela_num?: number | null;
          parcela_total?: number | null;
          romaneio_id?: string | null;
          status?: string | null;
          tenant_id?: string | null;
          valor_baixado?: number | null;
          valor_total?: number;
        };
        Relationships: [
          {
            foreignKeyName: 'contas_receber_categoria_id_fkey';
            columns: ['categoria_id'];
            isOneToOne: false;
            referencedRelation: 'categorias_sistema';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'contas_receber_conta_bancaria_id_fkey';
            columns: ['conta_bancaria_id'];
            isOneToOne: false;
            referencedRelation: 'contas_bancarias';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'contas_receber_lote_id_fkey';
            columns: ['lote_id'];
            isOneToOne: false;
            referencedRelation: 'lotes';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'contas_receber_lote_id_fkey';
            columns: ['lote_id'];
            isOneToOne: false;
            referencedRelation: 'vw_lotes_simulador';
            referencedColumns: ['lote_id'];
          },
          {
            foreignKeyName: 'contas_receber_nota_saida_id_fkey';
            columns: ['nota_saida_id'];
            isOneToOne: false;
            referencedRelation: 'notas_saida';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'contas_receber_romaneio_id_fkey';
            columns: ['romaneio_id'];
            isOneToOne: false;
            referencedRelation: 'romaneios';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'fk_contas_receber_cliente';
            columns: ['cliente_id'];
            isOneToOne: false;
            referencedRelation: 'parceiros';
            referencedColumns: ['id'];
          },
        ];
      };
      contratos: {
        Row: {
          aprovacao: string;
          aprovacao_motivo: string | null;
          aprovacao_solicitada_em: string | null;
          aprovacao_solicitada_por: string | null;
          aprovado_em: string | null;
          aprovado_por: string | null;
          cliente_id: string | null;
          created_at: string | null;
          data_fim: string | null;
          data_inicio: string | null;
          descricao: string | null;
          fazenda_id: string | null;
          fornecedor_id: string | null;
          id: string;
          mecanismo_preco: string | null;
          moeda: string;
          numero_contrato: string;
          preco_unitario: number | null;
          produto_nome: string | null;
          quantidade: number | null;
          status: string | null;
          tenant_id: string | null;
          tipo: string | null;
          unidade: string | null;
          valor_total: number | null;
          volume_entregue: number;
        };
        ComputedFields: never;
        Insert: {
          aprovacao?: string;
          aprovacao_motivo?: string | null;
          aprovacao_solicitada_em?: string | null;
          aprovacao_solicitada_por?: string | null;
          aprovado_em?: string | null;
          aprovado_por?: string | null;
          cliente_id?: string | null;
          created_at?: string | null;
          data_fim?: string | null;
          data_inicio?: string | null;
          descricao?: string | null;
          fazenda_id?: string | null;
          fornecedor_id?: string | null;
          id?: string;
          mecanismo_preco?: string | null;
          moeda?: string;
          numero_contrato: string;
          preco_unitario?: number | null;
          produto_nome?: string | null;
          quantidade?: number | null;
          status?: string | null;
          tenant_id?: string | null;
          tipo?: string | null;
          unidade?: string | null;
          valor_total?: number | null;
          volume_entregue?: number;
        };
        Update: {
          aprovacao?: string;
          aprovacao_motivo?: string | null;
          aprovacao_solicitada_em?: string | null;
          aprovacao_solicitada_por?: string | null;
          aprovado_em?: string | null;
          aprovado_por?: string | null;
          cliente_id?: string | null;
          created_at?: string | null;
          data_fim?: string | null;
          data_inicio?: string | null;
          descricao?: string | null;
          fazenda_id?: string | null;
          fornecedor_id?: string | null;
          id?: string;
          mecanismo_preco?: string | null;
          moeda?: string;
          numero_contrato?: string;
          preco_unitario?: number | null;
          produto_nome?: string | null;
          quantidade?: number | null;
          status?: string | null;
          tenant_id?: string | null;
          tipo?: string | null;
          unidade?: string | null;
          valor_total?: number | null;
          volume_entregue?: number;
        };
        Relationships: [
          {
            foreignKeyName: 'contratos_cliente_id_fkey';
            columns: ['cliente_id'];
            isOneToOne: false;
            referencedRelation: 'parceiros';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'contratos_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'contratos_fornecedor_id_fkey';
            columns: ['fornecedor_id'];
            isOneToOne: false;
            referencedRelation: 'parceiros';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'contratos_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      contratos_barter: {
        Row: {
          contrato_id: string;
          created_at: string;
          created_by: string | null;
          data_prevista: string | null;
          deposito_id: string | null;
          descricao: string;
          id: string;
          observacao: string | null;
          produto_id: string | null;
          quantidade: number;
          recebido_em: string | null;
          status: string;
          tenant_id: string;
          unidade: string;
          valor_unitario: number;
        };
        ComputedFields: never;
        Insert: {
          contrato_id: string;
          created_at?: string;
          created_by?: string | null;
          data_prevista?: string | null;
          deposito_id?: string | null;
          descricao: string;
          id?: string;
          observacao?: string | null;
          produto_id?: string | null;
          quantidade: number;
          recebido_em?: string | null;
          status?: string;
          tenant_id: string;
          unidade: string;
          valor_unitario: number;
        };
        Update: {
          contrato_id?: string;
          created_at?: string;
          created_by?: string | null;
          data_prevista?: string | null;
          deposito_id?: string | null;
          descricao?: string;
          id?: string;
          observacao?: string | null;
          produto_id?: string | null;
          quantidade?: number;
          recebido_em?: string | null;
          status?: string;
          tenant_id?: string;
          unidade?: string;
          valor_unitario?: number;
        };
        Relationships: [
          {
            foreignKeyName: 'contratos_barter_contrato_id_fkey';
            columns: ['contrato_id'];
            isOneToOne: false;
            referencedRelation: 'contratos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'contratos_barter_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'produtos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'contratos_barter_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_abc_curve';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'contratos_barter_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_rupture_risk';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'contratos_barter_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_turnover';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'contratos_barter_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_valuation_summary';
            referencedColumns: ['produto_id'];
          },
        ];
      };
      contratos_cronograma: {
        Row: {
          contrato_id: string;
          created_at: string;
          created_by: string | null;
          data_prevista: string;
          id: string;
          observacao: string | null;
          status: string;
          tenant_id: string;
          valor: number;
        };
        ComputedFields: never;
        Insert: {
          contrato_id: string;
          created_at?: string;
          created_by?: string | null;
          data_prevista: string;
          id?: string;
          observacao?: string | null;
          status?: string;
          tenant_id: string;
          valor: number;
        };
        Update: {
          contrato_id?: string;
          created_at?: string;
          created_by?: string | null;
          data_prevista?: string;
          id?: string;
          observacao?: string | null;
          status?: string;
          tenant_id?: string;
          valor?: number;
        };
        Relationships: [
          {
            foreignKeyName: 'contratos_cronograma_contrato_id_fkey';
            columns: ['contrato_id'];
            isOneToOne: false;
            referencedRelation: 'contratos';
            referencedColumns: ['id'];
          },
        ];
      };
      contratos_fixacoes: {
        Row: {
          contrato_id: string;
          created_at: string;
          created_by: string | null;
          data_fixacao: string;
          id: string;
          observacao: string | null;
          preco_unitario: number;
          quantidade: number;
          tenant_id: string;
        };
        ComputedFields: never;
        Insert: {
          contrato_id: string;
          created_at?: string;
          created_by?: string | null;
          data_fixacao?: string;
          id?: string;
          observacao?: string | null;
          preco_unitario: number;
          quantidade: number;
          tenant_id: string;
        };
        Update: {
          contrato_id?: string;
          created_at?: string;
          created_by?: string | null;
          data_fixacao?: string;
          id?: string;
          observacao?: string | null;
          preco_unitario?: number;
          quantidade?: number;
          tenant_id?: string;
        };
        Relationships: [
          {
            foreignKeyName: 'contratos_fixacoes_contrato_id_fkey';
            columns: ['contrato_id'];
            isOneToOne: false;
            referencedRelation: 'contratos';
            referencedColumns: ['id'];
          },
        ];
      };
      contratos_hedge: {
        Row: {
          ativo_referencia: string | null;
          contrato_id: string;
          corretora: string | null;
          created_at: string;
          created_by: string | null;
          encerrada_em: string | null;
          id: string;
          instrumento: string;
          observacao: string | null;
          preco_encerramento: number | null;
          preco_travado: number;
          quantidade_arroba: number;
          status: string;
          tenant_id: string;
          vencimento: string;
        };
        ComputedFields: never;
        Insert: {
          ativo_referencia?: string | null;
          contrato_id: string;
          corretora?: string | null;
          created_at?: string;
          created_by?: string | null;
          encerrada_em?: string | null;
          id?: string;
          instrumento: string;
          observacao?: string | null;
          preco_encerramento?: number | null;
          preco_travado: number;
          quantidade_arroba: number;
          status?: string;
          tenant_id: string;
          vencimento: string;
        };
        Update: {
          ativo_referencia?: string | null;
          contrato_id?: string;
          corretora?: string | null;
          created_at?: string;
          created_by?: string | null;
          encerrada_em?: string | null;
          id?: string;
          instrumento?: string;
          observacao?: string | null;
          preco_encerramento?: number | null;
          preco_travado?: number;
          quantidade_arroba?: number;
          status?: string;
          tenant_id?: string;
          vencimento?: string;
        };
        Relationships: [
          {
            foreignKeyName: 'contratos_hedge_contrato_id_fkey';
            columns: ['contrato_id'];
            isOneToOne: false;
            referencedRelation: 'contratos';
            referencedColumns: ['id'];
          },
        ];
      };
      custos_animal: {
        Row: {
          animal_id: string | null;
          created_at: string | null;
          data_consumo: string | null;
          dieta_id: string | null;
          fase: string | null;
          fazenda_id: string | null;
          id: string;
          lote_id: string | null;
          produto_id: string | null;
          quantidade_consumida: number | null;
          tenant_id: string | null;
          trato_id: string | null;
          valor_total_aplicado: number | null;
          valor_unitario_aplicado: number | null;
        };
        ComputedFields: never;
        Insert: {
          animal_id?: string | null;
          created_at?: string | null;
          data_consumo?: string | null;
          dieta_id?: string | null;
          fase?: string | null;
          fazenda_id?: string | null;
          id?: string;
          lote_id?: string | null;
          produto_id?: string | null;
          quantidade_consumida?: number | null;
          tenant_id?: string | null;
          trato_id?: string | null;
          valor_total_aplicado?: number | null;
          valor_unitario_aplicado?: number | null;
        };
        Update: {
          animal_id?: string | null;
          created_at?: string | null;
          data_consumo?: string | null;
          dieta_id?: string | null;
          fase?: string | null;
          fazenda_id?: string | null;
          id?: string;
          lote_id?: string | null;
          produto_id?: string | null;
          quantidade_consumida?: number | null;
          tenant_id?: string | null;
          trato_id?: string | null;
          valor_total_aplicado?: number | null;
          valor_unitario_aplicado?: number | null;
        };
        Relationships: [
          {
            foreignKeyName: 'custos_animal_animal_id_fkey';
            columns: ['animal_id'];
            isOneToOne: false;
            referencedRelation: 'animais';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'custos_animal_animal_id_fkey';
            columns: ['animal_id'];
            isOneToOne: false;
            referencedRelation: 'vw_animais_metricas_dashboard';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'custos_animal_animal_id_fkey';
            columns: ['animal_id'];
            isOneToOne: false;
            referencedRelation: 'vw_custeio_cabeca_diario';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'custos_animal_dieta_id_fkey';
            columns: ['dieta_id'];
            isOneToOne: false;
            referencedRelation: 'dietas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'custos_animal_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'custos_animal_lote_id_fkey';
            columns: ['lote_id'];
            isOneToOne: false;
            referencedRelation: 'lotes';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'custos_animal_lote_id_fkey';
            columns: ['lote_id'];
            isOneToOne: false;
            referencedRelation: 'vw_lotes_simulador';
            referencedColumns: ['lote_id'];
          },
          {
            foreignKeyName: 'custos_animal_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'produtos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'custos_animal_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_abc_curve';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'custos_animal_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_rupture_risk';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'custos_animal_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_turnover';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'custos_animal_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_valuation_summary';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'custos_animal_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      deposito_categorias_permitidas: {
        Row: {
          categoria_permitida: string;
          id: string;
          tenant_id: string;
          tipo_deposito: string;
        };
        ComputedFields: never;
        Insert: {
          categoria_permitida: string;
          id?: string;
          tenant_id: string;
          tipo_deposito: string;
        };
        Update: {
          categoria_permitida?: string;
          id?: string;
          tenant_id?: string;
          tipo_deposito?: string;
        };
        Relationships: [];
      };
      depositos: {
        Row: {
          capacidade_maxima: number | null;
          categorias_permitidas: string[] | null;
          created_at: string;
          custo_operacional: number | null;
          deleted_at: string | null;
          descricao: string | null;
          fazenda_id: string;
          id: string;
          localizacao_tecnica: string | null;
          nome: string;
          possui_termometria: boolean;
          responsavel_tecnico: string | null;
          status: string;
          tenant_id: string;
          tipo: string | null;
          unidade_capacidade: string | null;
        };
        ComputedFields: never;
        Insert: {
          capacidade_maxima?: number | null;
          categorias_permitidas?: string[] | null;
          created_at?: string;
          custo_operacional?: number | null;
          deleted_at?: string | null;
          descricao?: string | null;
          fazenda_id: string;
          id?: string;
          localizacao_tecnica?: string | null;
          nome: string;
          possui_termometria?: boolean;
          responsavel_tecnico?: string | null;
          status?: string;
          tenant_id: string;
          tipo?: string | null;
          unidade_capacidade?: string | null;
        };
        Update: {
          capacidade_maxima?: number | null;
          categorias_permitidas?: string[] | null;
          created_at?: string;
          custo_operacional?: number | null;
          deleted_at?: string | null;
          descricao?: string | null;
          fazenda_id?: string;
          id?: string;
          localizacao_tecnica?: string | null;
          nome?: string;
          possui_termometria?: boolean;
          responsavel_tecnico?: string | null;
          status?: string;
          tenant_id?: string;
          tipo?: string | null;
          unidade_capacidade?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'depositos_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
        ];
      };
      dietas: {
        Row: {
          consumo_esperado: number | null;
          created_at: string | null;
          custo_por_kg: number | null;
          data_registro: string | null;
          data_vigencia: string | null;
          deleted_at: string | null;
          descricao: string | null;
          fazenda_id: string | null;
          id: string;
          ingredientes: Json | null;
          ndt: number | null;
          nome: string;
          pb: number | null;
          percentual_ms: number | null;
          status: string | null;
          tenant_id: string | null;
          tipo: string | null;
          vigencia_bloqueante: boolean;
        };
        ComputedFields: never;
        Insert: {
          consumo_esperado?: number | null;
          created_at?: string | null;
          custo_por_kg?: number | null;
          data_registro?: string | null;
          data_vigencia?: string | null;
          deleted_at?: string | null;
          descricao?: string | null;
          fazenda_id?: string | null;
          id?: string;
          ingredientes?: Json | null;
          ndt?: number | null;
          nome: string;
          pb?: number | null;
          percentual_ms?: number | null;
          status?: string | null;
          tenant_id?: string | null;
          tipo?: string | null;
          vigencia_bloqueante?: boolean;
        };
        Update: {
          consumo_esperado?: number | null;
          created_at?: string | null;
          custo_por_kg?: number | null;
          data_registro?: string | null;
          data_vigencia?: string | null;
          deleted_at?: string | null;
          descricao?: string | null;
          fazenda_id?: string | null;
          id?: string;
          ingredientes?: Json | null;
          ndt?: number | null;
          nome?: string;
          pb?: number | null;
          percentual_ms?: number | null;
          status?: string | null;
          tenant_id?: string | null;
          tipo?: string | null;
          vigencia_bloqueante?: boolean;
        };
        Relationships: [
          {
            foreignKeyName: 'dietas_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'dietas_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      doc_sequences: {
        Row: {
          tenant_id: string;
          tipo: string;
          ultimo: number;
        };
        ComputedFields: never;
        Insert: {
          tenant_id: string;
          tipo: string;
          ultimo?: number;
        };
        Update: {
          tenant_id?: string;
          tipo?: string;
          ultimo?: number;
        };
        Relationships: [];
      };
      estacoes_monta: {
        Row: {
          created_at: string;
          data_fim: string;
          data_inicio: string;
          deleted_at: string | null;
          fazenda_id: string;
          id: string;
          meta_prenhez_pct: number | null;
          nome: string;
          observacoes: string | null;
          tenant_id: string;
        };
        ComputedFields: never;
        Insert: {
          created_at?: string;
          data_fim: string;
          data_inicio: string;
          deleted_at?: string | null;
          fazenda_id: string;
          id?: string;
          meta_prenhez_pct?: number | null;
          nome: string;
          observacoes?: string | null;
          tenant_id: string;
        };
        Update: {
          created_at?: string;
          data_fim?: string;
          data_inicio?: string;
          deleted_at?: string | null;
          fazenda_id?: string;
          id?: string;
          meta_prenhez_pct?: number | null;
          nome?: string;
          observacoes?: string | null;
          tenant_id?: string;
        };
        Relationships: [
          {
            foreignKeyName: 'estacoes_monta_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
        ];
      };
      estoque_ncms: {
        Row: {
          codigo: string;
          created_at: string | null;
          descricao: string;
          id: string;
          is_active: boolean | null;
          tenant_id: string;
          updated_at: string | null;
        };
        ComputedFields: never;
        Insert: {
          codigo: string;
          created_at?: string | null;
          descricao: string;
          id?: string;
          is_active?: boolean | null;
          tenant_id: string;
          updated_at?: string | null;
        };
        Update: {
          codigo?: string;
          created_at?: string | null;
          descricao?: string;
          id?: string;
          is_active?: boolean | null;
          tenant_id?: string;
          updated_at?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'estoque_ncms_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      eventos_reprodutivos: {
        Row: {
          animal_id: string | null;
          aptidao_id: string | null;
          created_at: string | null;
          custo: number | null;
          data_cobertura: string | null;
          data_evento: string;
          data_parto_previsto: string | null;
          deleted_at: string | null;
          dias_gestacao: number | null;
          dificuldade_parto: number | null;
          ecc: number | null;
          especie_id: string | null;
          fazenda_id: string | null;
          id: string;
          id_cria: string | null;
          metodo_diagnostico: string | null;
          numero_fetos: string | null;
          observacoes: string | null;
          partida_semen: string | null;
          periodo_secagem: number | null;
          peso_nascimento: number | null;
          protocolo_etapa_id: string | null;
          resultado: string | null;
          retencao_placenta: boolean | null;
          sexo_cria: string | null;
          status: string | null;
          teat_sealant: boolean | null;
          tecnico: string | null;
          tenant_id: string | null;
          tipo_evento: string | null;
          touro: string | null;
        };
        ComputedFields: never;
        Insert: {
          animal_id?: string | null;
          aptidao_id?: string | null;
          created_at?: string | null;
          custo?: number | null;
          data_cobertura?: string | null;
          data_evento?: string;
          data_parto_previsto?: string | null;
          deleted_at?: string | null;
          dias_gestacao?: number | null;
          dificuldade_parto?: number | null;
          ecc?: number | null;
          especie_id?: string | null;
          fazenda_id?: string | null;
          id?: string;
          id_cria?: string | null;
          metodo_diagnostico?: string | null;
          numero_fetos?: string | null;
          observacoes?: string | null;
          partida_semen?: string | null;
          periodo_secagem?: number | null;
          peso_nascimento?: number | null;
          protocolo_etapa_id?: string | null;
          resultado?: string | null;
          retencao_placenta?: boolean | null;
          sexo_cria?: string | null;
          status?: string | null;
          teat_sealant?: boolean | null;
          tecnico?: string | null;
          tenant_id?: string | null;
          tipo_evento?: string | null;
          touro?: string | null;
        };
        Update: {
          animal_id?: string | null;
          aptidao_id?: string | null;
          created_at?: string | null;
          custo?: number | null;
          data_cobertura?: string | null;
          data_evento?: string;
          data_parto_previsto?: string | null;
          deleted_at?: string | null;
          dias_gestacao?: number | null;
          dificuldade_parto?: number | null;
          ecc?: number | null;
          especie_id?: string | null;
          fazenda_id?: string | null;
          id?: string;
          id_cria?: string | null;
          metodo_diagnostico?: string | null;
          numero_fetos?: string | null;
          observacoes?: string | null;
          partida_semen?: string | null;
          periodo_secagem?: number | null;
          peso_nascimento?: number | null;
          protocolo_etapa_id?: string | null;
          resultado?: string | null;
          retencao_placenta?: boolean | null;
          sexo_cria?: string | null;
          status?: string | null;
          teat_sealant?: boolean | null;
          tecnico?: string | null;
          tenant_id?: string | null;
          tipo_evento?: string | null;
          touro?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'eventos_reprodutivos_animal_id_fkey';
            columns: ['animal_id'];
            isOneToOne: false;
            referencedRelation: 'animais';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'eventos_reprodutivos_animal_id_fkey';
            columns: ['animal_id'];
            isOneToOne: false;
            referencedRelation: 'vw_animais_metricas_dashboard';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'eventos_reprodutivos_animal_id_fkey';
            columns: ['animal_id'];
            isOneToOne: false;
            referencedRelation: 'vw_custeio_cabeca_diario';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'eventos_reprodutivos_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'eventos_reprodutivos_protocolo_etapa_id_fkey';
            columns: ['protocolo_etapa_id'];
            isOneToOne: false;
            referencedRelation: 'protocolo_etapas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'eventos_reprodutivos_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      extrato_linhas: {
        Row: {
          arquivo: string | null;
          chave: string;
          conta_bancaria_id: string;
          created_at: string;
          data: string;
          descricao: string;
          id: string;
          importado_por: string | null;
          movimento_id: string | null;
          observacao: string | null;
          resolvido_em: string | null;
          status: string;
          tenant_id: string;
          titulo_criado: boolean;
          titulo_id: string | null;
          titulo_tipo: string | null;
          valor: number;
        };
        ComputedFields: never;
        Insert: {
          arquivo?: string | null;
          chave: string;
          conta_bancaria_id: string;
          created_at?: string;
          data: string;
          descricao: string;
          id?: string;
          importado_por?: string | null;
          movimento_id?: string | null;
          observacao?: string | null;
          resolvido_em?: string | null;
          status?: string;
          tenant_id: string;
          titulo_criado?: boolean;
          titulo_id?: string | null;
          titulo_tipo?: string | null;
          valor: number;
        };
        Update: {
          arquivo?: string | null;
          chave?: string;
          conta_bancaria_id?: string;
          created_at?: string;
          data?: string;
          descricao?: string;
          id?: string;
          importado_por?: string | null;
          movimento_id?: string | null;
          observacao?: string | null;
          resolvido_em?: string | null;
          status?: string;
          tenant_id?: string;
          titulo_criado?: boolean;
          titulo_id?: string | null;
          titulo_tipo?: string | null;
          valor?: number;
        };
        Relationships: [
          {
            foreignKeyName: 'extrato_linhas_conta_bancaria_id_fkey';
            columns: ['conta_bancaria_id'];
            isOneToOne: false;
            referencedRelation: 'contas_bancarias';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'extrato_linhas_movimento_id_fkey';
            columns: ['movimento_id'];
            isOneToOne: false;
            referencedRelation: 'movimentos_bancarios';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'extrato_linhas_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      failed_logins: {
        Row: {
          attempts: number;
          email: string;
          last_attempt: string;
          locked_until: string | null;
        };
        ComputedFields: never;
        Insert: {
          attempts?: number;
          email: string;
          last_attempt?: string;
          locked_until?: string | null;
        };
        Update: {
          attempts?: number;
          email?: string;
          last_attempt?: string;
          locked_until?: string | null;
        };
        Relationships: [];
      };
      fazendas: {
        Row: {
          area_ha: number | null;
          area_total: number | null;
          area_util: number | null;
          bairro: string | null;
          car: string | null;
          cep: string | null;
          cod_mun_ibge: string | null;
          complemento: string | null;
          configuracoes: NonNullable<Json>;
          created_at: string | null;
          endereco: string | null;
          id: string;
          ie_produtor: string | null;
          lcdpr_caepf: string | null;
          localizacao: string | null;
          municipio: string | null;
          nirf: string | null;
          nome: string;
          numero: string | null;
          observacoes: string | null;
          participacao_pct: number | null;
          peso_abate_kg: number | null;
          peso_meta_abate: number | null;
          rendimento_carcaca: number | null;
          situacao_ambiental: string | null;
          tenant_id: string | null;
          tipo_exploracao: number | null;
          uf: string | null;
          unidade_id: string | null;
          valor_arroba_venda: number | null;
        };
        ComputedFields: never;
        Insert: {
          area_ha?: number | null;
          area_total?: number | null;
          area_util?: number | null;
          bairro?: string | null;
          car?: string | null;
          cep?: string | null;
          cod_mun_ibge?: string | null;
          complemento?: string | null;
          configuracoes?: NonNullable<Json>;
          created_at?: string | null;
          endereco?: string | null;
          id?: string;
          ie_produtor?: string | null;
          lcdpr_caepf?: string | null;
          localizacao?: string | null;
          municipio?: string | null;
          nirf?: string | null;
          nome: string;
          numero?: string | null;
          observacoes?: string | null;
          participacao_pct?: number | null;
          peso_abate_kg?: number | null;
          peso_meta_abate?: number | null;
          rendimento_carcaca?: number | null;
          situacao_ambiental?: string | null;
          tenant_id?: string | null;
          tipo_exploracao?: number | null;
          uf?: string | null;
          unidade_id?: string | null;
          valor_arroba_venda?: number | null;
        };
        Update: {
          area_ha?: number | null;
          area_total?: number | null;
          area_util?: number | null;
          bairro?: string | null;
          car?: string | null;
          cep?: string | null;
          cod_mun_ibge?: string | null;
          complemento?: string | null;
          configuracoes?: NonNullable<Json>;
          created_at?: string | null;
          endereco?: string | null;
          id?: string;
          ie_produtor?: string | null;
          lcdpr_caepf?: string | null;
          localizacao?: string | null;
          municipio?: string | null;
          nirf?: string | null;
          nome?: string;
          numero?: string | null;
          observacoes?: string | null;
          participacao_pct?: number | null;
          peso_abate_kg?: number | null;
          peso_meta_abate?: number | null;
          rendimento_carcaca?: number | null;
          situacao_ambiental?: string | null;
          tenant_id?: string | null;
          tipo_exploracao?: number | null;
          uf?: string | null;
          unidade_id?: string | null;
          valor_arroba_venda?: number | null;
        };
        Relationships: [
          {
            foreignKeyName: 'fazendas_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'fazendas_unidade_id_fkey';
            columns: ['unidade_id'];
            isOneToOne: false;
            referencedRelation: 'unidades';
            referencedColumns: ['id'];
          },
        ];
      };
      financiamentos: {
        Row: {
          conta_bancaria_id: string | null;
          created_at: string;
          created_by: string | null;
          data_contratacao: string;
          descricao: string;
          fazenda_id: string;
          id: string;
          instituicao: string | null;
          num_parcelas: number;
          primeiro_vencimento: string;
          sistema: string;
          taxa_juros_ano: number;
          tenant_id: string;
          tipo: string;
          total_a_pagar: number | null;
          valor: number;
        };
        ComputedFields: never;
        Insert: {
          conta_bancaria_id?: string | null;
          created_at?: string;
          created_by?: string | null;
          data_contratacao: string;
          descricao: string;
          fazenda_id: string;
          id?: string;
          instituicao?: string | null;
          num_parcelas: number;
          primeiro_vencimento: string;
          sistema: string;
          taxa_juros_ano: number;
          tenant_id: string;
          tipo: string;
          total_a_pagar?: number | null;
          valor: number;
        };
        Update: {
          conta_bancaria_id?: string | null;
          created_at?: string;
          created_by?: string | null;
          data_contratacao?: string;
          descricao?: string;
          fazenda_id?: string;
          id?: string;
          instituicao?: string | null;
          num_parcelas?: number;
          primeiro_vencimento?: string;
          sistema?: string;
          taxa_juros_ano?: number;
          tenant_id?: string;
          tipo?: string;
          total_a_pagar?: number | null;
          valor?: number;
        };
        Relationships: [
          {
            foreignKeyName: 'financiamentos_conta_bancaria_id_fkey';
            columns: ['conta_bancaria_id'];
            isOneToOne: false;
            referencedRelation: 'contas_bancarias';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'financiamentos_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'financiamentos_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      fornecedores: {
        Row: {
          created_at: string | null;
          documento: string | null;
          email: string | null;
          id: string;
          nome: string;
          telefone: string | null;
          tenant_id: string | null;
        };
        ComputedFields: never;
        Insert: {
          created_at?: string | null;
          documento?: string | null;
          email?: string | null;
          id?: string;
          nome: string;
          telefone?: string | null;
          tenant_id?: string | null;
        };
        Update: {
          created_at?: string | null;
          documento?: string | null;
          email?: string | null;
          id?: string;
          nome?: string;
          telefone?: string | null;
          tenant_id?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'fornecedores_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      frota_apontamentos: {
        Row: {
          atividade: string;
          created_at: string;
          created_by: string | null;
          custo_total: number | null;
          custo_unitario: number | null;
          data: string;
          fazenda_id: string | null;
          id: string;
          lote_id: string | null;
          maquina_id: string;
          observacao: string | null;
          operador: string | null;
          pasto_id: string | null;
          tenant_id: string;
          uso: number;
        };
        ComputedFields: never;
        Insert: {
          atividade: string;
          created_at?: string;
          created_by?: string | null;
          custo_total?: never;
          custo_unitario?: number | null;
          data?: string;
          fazenda_id?: string | null;
          id?: string;
          lote_id?: string | null;
          maquina_id: string;
          observacao?: string | null;
          operador?: string | null;
          pasto_id?: string | null;
          tenant_id: string;
          uso: number;
        };
        Update: {
          atividade?: string;
          created_at?: string;
          created_by?: string | null;
          custo_total?: never;
          custo_unitario?: number | null;
          data?: string;
          fazenda_id?: string | null;
          id?: string;
          lote_id?: string | null;
          maquina_id?: string;
          observacao?: string | null;
          operador?: string | null;
          pasto_id?: string | null;
          tenant_id?: string;
          uso?: number;
        };
        Relationships: [
          {
            foreignKeyName: 'frota_apontamentos_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'frota_apontamentos_lote_id_fkey';
            columns: ['lote_id'];
            isOneToOne: false;
            referencedRelation: 'lotes';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'frota_apontamentos_lote_id_fkey';
            columns: ['lote_id'];
            isOneToOne: false;
            referencedRelation: 'vw_lotes_simulador';
            referencedColumns: ['lote_id'];
          },
          {
            foreignKeyName: 'frota_apontamentos_maquina_id_fkey';
            columns: ['maquina_id'];
            isOneToOne: false;
            referencedRelation: 'maquinas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'frota_apontamentos_maquina_id_fkey';
            columns: ['maquina_id'];
            isOneToOne: false;
            referencedRelation: 'vw_frota_custo_maquina';
            referencedColumns: ['maquina_id'];
          },
          {
            foreignKeyName: 'frota_apontamentos_pasto_id_fkey';
            columns: ['pasto_id'];
            isOneToOne: false;
            referencedRelation: 'pastos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'frota_apontamentos_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      frota_fretes: {
        Row: {
          apontamento_id: string | null;
          cabecas: number | null;
          cliente_id: string | null;
          conta_pagar_id: string | null;
          conta_receber_id: string | null;
          created_at: string;
          created_by: string | null;
          data: string;
          destino: string | null;
          fazenda_id: string | null;
          id: string;
          lote_id: string | null;
          maquina_id: string | null;
          observacao: string | null;
          operador: string | null;
          origem: string | null;
          peso_kg: number | null;
          tenant_id: string;
          tipo: string;
          transportadora_id: string | null;
          uso: number | null;
          valor_cobrado: number;
          valor_terceiro: number;
        };
        ComputedFields: never;
        Insert: {
          apontamento_id?: string | null;
          cabecas?: number | null;
          cliente_id?: string | null;
          conta_pagar_id?: string | null;
          conta_receber_id?: string | null;
          created_at?: string;
          created_by?: string | null;
          data?: string;
          destino?: string | null;
          fazenda_id?: string | null;
          id?: string;
          lote_id?: string | null;
          maquina_id?: string | null;
          observacao?: string | null;
          operador?: string | null;
          origem?: string | null;
          peso_kg?: number | null;
          tenant_id: string;
          tipo: string;
          transportadora_id?: string | null;
          uso?: number | null;
          valor_cobrado?: number;
          valor_terceiro?: number;
        };
        Update: {
          apontamento_id?: string | null;
          cabecas?: number | null;
          cliente_id?: string | null;
          conta_pagar_id?: string | null;
          conta_receber_id?: string | null;
          created_at?: string;
          created_by?: string | null;
          data?: string;
          destino?: string | null;
          fazenda_id?: string | null;
          id?: string;
          lote_id?: string | null;
          maquina_id?: string | null;
          observacao?: string | null;
          operador?: string | null;
          origem?: string | null;
          peso_kg?: number | null;
          tenant_id?: string;
          tipo?: string;
          transportadora_id?: string | null;
          uso?: number | null;
          valor_cobrado?: number;
          valor_terceiro?: number;
        };
        Relationships: [
          {
            foreignKeyName: 'frota_fretes_apontamento_id_fkey';
            columns: ['apontamento_id'];
            isOneToOne: false;
            referencedRelation: 'frota_apontamentos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'frota_fretes_cliente_id_fkey';
            columns: ['cliente_id'];
            isOneToOne: false;
            referencedRelation: 'parceiros';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'frota_fretes_conta_pagar_id_fkey';
            columns: ['conta_pagar_id'];
            isOneToOne: false;
            referencedRelation: 'contas_pagar';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'frota_fretes_conta_receber_id_fkey';
            columns: ['conta_receber_id'];
            isOneToOne: false;
            referencedRelation: 'contas_receber';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'frota_fretes_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'frota_fretes_lote_id_fkey';
            columns: ['lote_id'];
            isOneToOne: false;
            referencedRelation: 'lotes';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'frota_fretes_lote_id_fkey';
            columns: ['lote_id'];
            isOneToOne: false;
            referencedRelation: 'vw_lotes_simulador';
            referencedColumns: ['lote_id'];
          },
          {
            foreignKeyName: 'frota_fretes_maquina_id_fkey';
            columns: ['maquina_id'];
            isOneToOne: false;
            referencedRelation: 'maquinas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'frota_fretes_maquina_id_fkey';
            columns: ['maquina_id'];
            isOneToOne: false;
            referencedRelation: 'vw_frota_custo_maquina';
            referencedColumns: ['maquina_id'];
          },
          {
            foreignKeyName: 'frota_fretes_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'frota_fretes_transportadora_id_fkey';
            columns: ['transportadora_id'];
            isOneToOne: false;
            referencedRelation: 'parceiros';
            referencedColumns: ['id'];
          },
        ];
      };
      frota_operadores: {
        Row: {
          ativo: boolean;
          cnh_categoria: string | null;
          cnh_validade: string | null;
          created_at: string;
          created_by: string | null;
          id: string;
          nome: string;
          observacao: string | null;
          telefone: string | null;
          tenant_id: string;
        };
        ComputedFields: never;
        Insert: {
          ativo?: boolean;
          cnh_categoria?: string | null;
          cnh_validade?: string | null;
          created_at?: string;
          created_by?: string | null;
          id?: string;
          nome: string;
          observacao?: string | null;
          telefone?: string | null;
          tenant_id: string;
        };
        Update: {
          ativo?: boolean;
          cnh_categoria?: string | null;
          cnh_validade?: string | null;
          created_at?: string;
          created_by?: string | null;
          id?: string;
          nome?: string;
          observacao?: string | null;
          telefone?: string | null;
          tenant_id?: string;
        };
        Relationships: [
          {
            foreignKeyName: 'frota_operadores_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      historico_movimentacao_animal: {
        Row: {
          animal_id: string | null;
          created_at: string | null;
          data_movimentacao: string | null;
          fazenda_id: string | null;
          fazenda_origem_id: string | null;
          gta_confirmada: boolean | null;
          id: string;
          lote_destino_id: string | null;
          lote_origem_id: string | null;
          motivo: string | null;
          requer_gta: boolean | null;
          tenant_id: string | null;
          user_id: string | null;
        };
        ComputedFields: never;
        Insert: {
          animal_id?: string | null;
          created_at?: string | null;
          data_movimentacao?: string | null;
          fazenda_id?: string | null;
          fazenda_origem_id?: string | null;
          gta_confirmada?: boolean | null;
          id?: string;
          lote_destino_id?: string | null;
          lote_origem_id?: string | null;
          motivo?: string | null;
          requer_gta?: boolean | null;
          tenant_id?: string | null;
          user_id?: string | null;
        };
        Update: {
          animal_id?: string | null;
          created_at?: string | null;
          data_movimentacao?: string | null;
          fazenda_id?: string | null;
          fazenda_origem_id?: string | null;
          gta_confirmada?: boolean | null;
          id?: string;
          lote_destino_id?: string | null;
          lote_origem_id?: string | null;
          motivo?: string | null;
          requer_gta?: boolean | null;
          tenant_id?: string | null;
          user_id?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'historico_movimentacao_animal_animal_id_fkey';
            columns: ['animal_id'];
            isOneToOne: false;
            referencedRelation: 'animais';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'historico_movimentacao_animal_animal_id_fkey';
            columns: ['animal_id'];
            isOneToOne: false;
            referencedRelation: 'vw_animais_metricas_dashboard';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'historico_movimentacao_animal_animal_id_fkey';
            columns: ['animal_id'];
            isOneToOne: false;
            referencedRelation: 'vw_custeio_cabeca_diario';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'historico_movimentacao_animal_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'historico_movimentacao_animal_fazenda_origem_id_fkey';
            columns: ['fazenda_origem_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'historico_movimentacao_animal_lote_destino_id_fkey';
            columns: ['lote_destino_id'];
            isOneToOne: false;
            referencedRelation: 'lotes';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'historico_movimentacao_animal_lote_destino_id_fkey';
            columns: ['lote_destino_id'];
            isOneToOne: false;
            referencedRelation: 'vw_lotes_simulador';
            referencedColumns: ['lote_id'];
          },
          {
            foreignKeyName: 'historico_movimentacao_animal_lote_origem_id_fkey';
            columns: ['lote_origem_id'];
            isOneToOne: false;
            referencedRelation: 'lotes';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'historico_movimentacao_animal_lote_origem_id_fkey';
            columns: ['lote_origem_id'];
            isOneToOne: false;
            referencedRelation: 'vw_lotes_simulador';
            referencedColumns: ['lote_id'];
          },
          {
            foreignKeyName: 'historico_movimentacao_animal_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      lcdpr_lancamentos: {
        Row: {
          ano_calendario: number;
          cod_conta_bancaria: string | null;
          cod_imovel: string;
          cod_natureza: string;
          cpf_cnpj_participante: string | null;
          created_at: string | null;
          data_lancamento: string;
          descricao: string | null;
          fazenda_id: string | null;
          id: string;
          nome_participante: string | null;
          num_documento: string | null;
          origem: string | null;
          origem_id: string | null;
          tenant_id: string | null;
          tipo: string;
          tipo_documento: number | null;
          tipo_lanc: number | null;
          unidade_id: string | null;
          valor: number;
        };
        ComputedFields: never;
        Insert: {
          ano_calendario: number;
          cod_conta_bancaria?: string | null;
          cod_imovel: string;
          cod_natureza: string;
          cpf_cnpj_participante?: string | null;
          created_at?: string | null;
          data_lancamento: string;
          descricao?: string | null;
          fazenda_id?: string | null;
          id?: string;
          nome_participante?: string | null;
          num_documento?: string | null;
          origem?: string | null;
          origem_id?: string | null;
          tenant_id?: string | null;
          tipo: string;
          tipo_documento?: number | null;
          tipo_lanc?: number | null;
          unidade_id?: string | null;
          valor?: number;
        };
        Update: {
          ano_calendario?: number;
          cod_conta_bancaria?: string | null;
          cod_imovel?: string;
          cod_natureza?: string;
          cpf_cnpj_participante?: string | null;
          created_at?: string | null;
          data_lancamento?: string;
          descricao?: string | null;
          fazenda_id?: string | null;
          id?: string;
          nome_participante?: string | null;
          num_documento?: string | null;
          origem?: string | null;
          origem_id?: string | null;
          tenant_id?: string | null;
          tipo?: string;
          tipo_documento?: number | null;
          tipo_lanc?: number | null;
          unidade_id?: string | null;
          valor?: number;
        };
        Relationships: [
          {
            foreignKeyName: 'lcdpr_lancamentos_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'lcdpr_lancamentos_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'lcdpr_lancamentos_unidade_id_fkey';
            columns: ['unidade_id'];
            isOneToOne: false;
            referencedRelation: 'unidades';
            referencedColumns: ['id'];
          },
        ];
      };
      lcdpr_terceiros: {
        Row: {
          cpf_cnpj: string;
          created_at: string | null;
          fazenda_id: string;
          id: string;
          nome: string;
          percentual: number;
          tenant_id: string;
          tipo_contraparte: number;
        };
        ComputedFields: never;
        Insert: {
          cpf_cnpj: string;
          created_at?: string | null;
          fazenda_id: string;
          id?: string;
          nome: string;
          percentual: number;
          tenant_id: string;
          tipo_contraparte: number;
        };
        Update: {
          cpf_cnpj?: string;
          created_at?: string | null;
          fazenda_id?: string;
          id?: string;
          nome?: string;
          percentual?: number;
          tenant_id?: string;
          tipo_contraparte?: number;
        };
        Relationships: [
          {
            foreignKeyName: 'lcdpr_terceiros_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'lcdpr_terceiros_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      lgpd_anonimizacoes: {
        Row: {
          feito_em: string;
          feito_por: string | null;
          id: string;
          motivo: string;
          parceiro_id: string;
          tenant_id: string;
        };
        ComputedFields: never;
        Insert: {
          feito_em?: string;
          feito_por?: string | null;
          id?: string;
          motivo: string;
          parceiro_id: string;
          tenant_id: string;
        };
        Update: {
          feito_em?: string;
          feito_por?: string | null;
          id?: string;
          motivo?: string;
          parceiro_id?: string;
          tenant_id?: string;
        };
        Relationships: [
          {
            foreignKeyName: 'lgpd_anonimizacoes_tenant_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      lgpd_consentimentos: {
        Row: {
          base_legal: string;
          concedido: boolean;
          created_at: string;
          finalidade: string;
          id: string;
          observacao: string | null;
          parceiro_id: string;
          registrado_por: string | null;
          tenant_id: string;
        };
        ComputedFields: never;
        Insert: {
          base_legal: string;
          concedido: boolean;
          created_at?: string;
          finalidade: string;
          id?: string;
          observacao?: string | null;
          parceiro_id: string;
          registrado_por?: string | null;
          tenant_id: string;
        };
        Update: {
          base_legal?: string;
          concedido?: boolean;
          created_at?: string;
          finalidade?: string;
          id?: string;
          observacao?: string | null;
          parceiro_id?: string;
          registrado_por?: string | null;
          tenant_id?: string;
        };
        Relationships: [
          {
            foreignKeyName: 'lgpd_consentimentos_parceiro_fkey';
            columns: ['parceiro_id'];
            isOneToOne: false;
            referencedRelation: 'parceiros';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'lgpd_consentimentos_tenant_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      lotes: {
        Row: {
          aptidao_id: string | null;
          capacidade: number | null;
          cor: string | null;
          created_at: string | null;
          custo_diario: number | null;
          custo_por_cabeca: number | null;
          custo_total_aquisicao: number | null;
          data_fim_prevista: string | null;
          data_inicio: string | null;
          data_limite: string | null;
          deleted_at: string | null;
          descricao: string | null;
          dias_ciclo: number | null;
          especie_id: string | null;
          exige_rastreabilidade: boolean | null;
          fazenda_id: string | null;
          finalidade: string | null;
          fornecedor: string | null;
          gmd_alvo: number | null;
          id: string;
          meta_rendimento_carcaca: number | null;
          nf_numero: string | null;
          nome: string;
          pasto_id: string | null;
          peso_alvo: number | null;
          peso_carcaca_alvo: number | null;
          peso_entrada: number | null;
          peso_medio_nota: number | null;
          programa_bonificacao: string | null;
          quantidade_nota: number | null;
          quantidade_recebida: number | null;
          regime_alimentar: string | null;
          sexo_permitido: string | null;
          status: string | null;
          tenant_id: string | null;
          updated_at: string | null;
        };
        ComputedFields: never;
        Insert: {
          aptidao_id?: string | null;
          capacidade?: number | null;
          cor?: string | null;
          created_at?: string | null;
          custo_diario?: number | null;
          custo_por_cabeca?: number | null;
          custo_total_aquisicao?: number | null;
          data_fim_prevista?: string | null;
          data_inicio?: string | null;
          data_limite?: string | null;
          deleted_at?: string | null;
          descricao?: string | null;
          dias_ciclo?: number | null;
          especie_id?: string | null;
          exige_rastreabilidade?: boolean | null;
          fazenda_id?: string | null;
          finalidade?: string | null;
          fornecedor?: string | null;
          gmd_alvo?: number | null;
          id?: string;
          meta_rendimento_carcaca?: number | null;
          nf_numero?: string | null;
          nome: string;
          pasto_id?: string | null;
          peso_alvo?: number | null;
          peso_carcaca_alvo?: number | null;
          peso_entrada?: number | null;
          peso_medio_nota?: number | null;
          programa_bonificacao?: string | null;
          quantidade_nota?: number | null;
          quantidade_recebida?: number | null;
          regime_alimentar?: string | null;
          sexo_permitido?: string | null;
          status?: string | null;
          tenant_id?: string | null;
          updated_at?: string | null;
        };
        Update: {
          aptidao_id?: string | null;
          capacidade?: number | null;
          cor?: string | null;
          created_at?: string | null;
          custo_diario?: number | null;
          custo_por_cabeca?: number | null;
          custo_total_aquisicao?: number | null;
          data_fim_prevista?: string | null;
          data_inicio?: string | null;
          data_limite?: string | null;
          deleted_at?: string | null;
          descricao?: string | null;
          dias_ciclo?: number | null;
          especie_id?: string | null;
          exige_rastreabilidade?: boolean | null;
          fazenda_id?: string | null;
          finalidade?: string | null;
          fornecedor?: string | null;
          gmd_alvo?: number | null;
          id?: string;
          meta_rendimento_carcaca?: number | null;
          nf_numero?: string | null;
          nome?: string;
          pasto_id?: string | null;
          peso_alvo?: number | null;
          peso_carcaca_alvo?: number | null;
          peso_entrada?: number | null;
          peso_medio_nota?: number | null;
          programa_bonificacao?: string | null;
          quantidade_nota?: number | null;
          quantidade_recebida?: number | null;
          regime_alimentar?: string | null;
          sexo_permitido?: string | null;
          status?: string | null;
          tenant_id?: string | null;
          updated_at?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'lotes_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'lotes_pasto_id_fkey';
            columns: ['pasto_id'];
            isOneToOne: false;
            referencedRelation: 'pastos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'lotes_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      lotes_compra: {
        Row: {
          categoria_predominante: string | null;
          comissao_corretor: number | null;
          created_at: string;
          data_chegada: string | null;
          data_compra: string;
          data_pesagem: string | null;
          data_primeiro_vencimento: string | null;
          dias_quarentena: number | null;
          exige_quarentena: boolean | null;
          fazenda_destino_id: string | null;
          fazenda_id: string | null;
          finalidade: string | null;
          forma_pagamento: string | null;
          fornecedor_id: string | null;
          frete_por_conta: string | null;
          gta: string | null;
          gta_emissao: string | null;
          gta_numero: string | null;
          gta_serie: string | null;
          gta_validade: string | null;
          id: string;
          integracao_financeira: string | null;
          intervalo_parcelas_dias: number | null;
          local_pesagem: string | null;
          lote_custo_aplicado: number | null;
          lote_destino_id: string | null;
          lote_peso_aplicado_kg: number | null;
          lote_qtd_aplicada: number | null;
          mortos_transporte: number | null;
          motorista: string | null;
          municipio_origem: string | null;
          nome_corretor: string | null;
          nota_entrada_id: string | null;
          nota_fiscal: string | null;
          num_parcelas: number | null;
          numero_cargas: number | null;
          observacoes: string | null;
          pasto_destino_id: string | null;
          peso_chegada_kg: number | null;
          peso_medio_kg: number | null;
          peso_total_kg: number | null;
          placa_veiculo: string | null;
          preco_arroba: number | null;
          quantidade_cabecas: number;
          quebra_transporte_pct: number | null;
          raca_predominante: string | null;
          status: string;
          status_sanitario: string | null;
          tenant_id: string;
          total_arrobas: number | null;
          transportadora: string | null;
          uf_origem: string | null;
          valor_desconto: number | null;
          valor_entrada: number | null;
          valor_frete: number | null;
          valor_total: number | null;
        };
        ComputedFields: never;
        Insert: {
          categoria_predominante?: string | null;
          comissao_corretor?: number | null;
          created_at?: string;
          data_chegada?: string | null;
          data_compra: string;
          data_pesagem?: string | null;
          data_primeiro_vencimento?: string | null;
          dias_quarentena?: number | null;
          exige_quarentena?: boolean | null;
          fazenda_destino_id?: string | null;
          fazenda_id?: string | null;
          finalidade?: string | null;
          forma_pagamento?: string | null;
          fornecedor_id?: string | null;
          frete_por_conta?: string | null;
          gta?: string | null;
          gta_emissao?: string | null;
          gta_numero?: string | null;
          gta_serie?: string | null;
          gta_validade?: string | null;
          id?: string;
          integracao_financeira?: string | null;
          intervalo_parcelas_dias?: number | null;
          local_pesagem?: string | null;
          lote_custo_aplicado?: number | null;
          lote_destino_id?: string | null;
          lote_peso_aplicado_kg?: number | null;
          lote_qtd_aplicada?: number | null;
          mortos_transporte?: number | null;
          motorista?: string | null;
          municipio_origem?: string | null;
          nome_corretor?: string | null;
          nota_entrada_id?: string | null;
          nota_fiscal?: string | null;
          num_parcelas?: number | null;
          numero_cargas?: number | null;
          observacoes?: string | null;
          pasto_destino_id?: string | null;
          peso_chegada_kg?: number | null;
          peso_medio_kg?: number | null;
          peso_total_kg?: number | null;
          placa_veiculo?: string | null;
          preco_arroba?: number | null;
          quantidade_cabecas: number;
          quebra_transporte_pct?: number | null;
          raca_predominante?: string | null;
          status?: string;
          status_sanitario?: string | null;
          tenant_id: string;
          total_arrobas?: number | null;
          transportadora?: string | null;
          uf_origem?: string | null;
          valor_desconto?: number | null;
          valor_entrada?: number | null;
          valor_frete?: number | null;
          valor_total?: number | null;
        };
        Update: {
          categoria_predominante?: string | null;
          comissao_corretor?: number | null;
          created_at?: string;
          data_chegada?: string | null;
          data_compra?: string;
          data_pesagem?: string | null;
          data_primeiro_vencimento?: string | null;
          dias_quarentena?: number | null;
          exige_quarentena?: boolean | null;
          fazenda_destino_id?: string | null;
          fazenda_id?: string | null;
          finalidade?: string | null;
          forma_pagamento?: string | null;
          fornecedor_id?: string | null;
          frete_por_conta?: string | null;
          gta?: string | null;
          gta_emissao?: string | null;
          gta_numero?: string | null;
          gta_serie?: string | null;
          gta_validade?: string | null;
          id?: string;
          integracao_financeira?: string | null;
          intervalo_parcelas_dias?: number | null;
          local_pesagem?: string | null;
          lote_custo_aplicado?: number | null;
          lote_destino_id?: string | null;
          lote_peso_aplicado_kg?: number | null;
          lote_qtd_aplicada?: number | null;
          mortos_transporte?: number | null;
          motorista?: string | null;
          municipio_origem?: string | null;
          nome_corretor?: string | null;
          nota_entrada_id?: string | null;
          nota_fiscal?: string | null;
          num_parcelas?: number | null;
          numero_cargas?: number | null;
          observacoes?: string | null;
          pasto_destino_id?: string | null;
          peso_chegada_kg?: number | null;
          peso_medio_kg?: number | null;
          peso_total_kg?: number | null;
          placa_veiculo?: string | null;
          preco_arroba?: number | null;
          quantidade_cabecas?: number;
          quebra_transporte_pct?: number | null;
          raca_predominante?: string | null;
          status?: string;
          status_sanitario?: string | null;
          tenant_id?: string;
          total_arrobas?: number | null;
          transportadora?: string | null;
          uf_origem?: string | null;
          valor_desconto?: number | null;
          valor_entrada?: number | null;
          valor_frete?: number | null;
          valor_total?: number | null;
        };
        Relationships: [
          {
            foreignKeyName: 'lotes_compra_fazenda_destino_id_fkey';
            columns: ['fazenda_destino_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'lotes_compra_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'lotes_compra_fornecedor_id_fkey';
            columns: ['fornecedor_id'];
            isOneToOne: false;
            referencedRelation: 'parceiros';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'lotes_compra_lote_destino_id_fkey';
            columns: ['lote_destino_id'];
            isOneToOne: false;
            referencedRelation: 'lotes';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'lotes_compra_lote_destino_id_fkey';
            columns: ['lote_destino_id'];
            isOneToOne: false;
            referencedRelation: 'vw_lotes_simulador';
            referencedColumns: ['lote_id'];
          },
          {
            foreignKeyName: 'lotes_compra_nota_entrada_id_fkey';
            columns: ['nota_entrada_id'];
            isOneToOne: false;
            referencedRelation: 'notas_entrada';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'lotes_compra_nota_entrada_id_fkey';
            columns: ['nota_entrada_id'];
            isOneToOne: false;
            referencedRelation: 'vw_creditos_fiscais_compras';
            referencedColumns: ['nota_id'];
          },
          {
            foreignKeyName: 'lotes_compra_pasto_destino_id_fkey';
            columns: ['pasto_destino_id'];
            isOneToOne: false;
            referencedRelation: 'pastos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'lotes_compra_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      manutencao_frota: {
        Row: {
          conta_pagar_id: string | null;
          created_at: string | null;
          custo: number | null;
          custo_mao_obra: number | null;
          custo_pecas_estoque: number;
          custo_pecas_externas: number | null;
          data_fim: string | null;
          data_inicio: string;
          descricao: string | null;
          estoque_id: string | null;
          fazenda_id: string | null;
          fornecedor_id: string | null;
          id: string;
          maquina_id: string | null;
          plano_id: string | null;
          responsavel: string | null;
          status: string | null;
          tenant_id: string | null;
          tipo: string | null;
          tipo_manutencao: string | null;
          valor_medidor: number | null;
        };
        ComputedFields: never;
        Insert: {
          conta_pagar_id?: string | null;
          created_at?: string | null;
          custo?: number | null;
          custo_mao_obra?: number | null;
          custo_pecas_estoque?: number;
          custo_pecas_externas?: number | null;
          data_fim?: string | null;
          data_inicio?: string;
          descricao?: string | null;
          estoque_id?: string | null;
          fazenda_id?: string | null;
          fornecedor_id?: string | null;
          id?: string;
          maquina_id?: string | null;
          plano_id?: string | null;
          responsavel?: string | null;
          status?: string | null;
          tenant_id?: string | null;
          tipo?: string | null;
          tipo_manutencao?: string | null;
          valor_medidor?: number | null;
        };
        Update: {
          conta_pagar_id?: string | null;
          created_at?: string | null;
          custo?: number | null;
          custo_mao_obra?: number | null;
          custo_pecas_estoque?: number;
          custo_pecas_externas?: number | null;
          data_fim?: string | null;
          data_inicio?: string;
          descricao?: string | null;
          estoque_id?: string | null;
          fazenda_id?: string | null;
          fornecedor_id?: string | null;
          id?: string;
          maquina_id?: string | null;
          plano_id?: string | null;
          responsavel?: string | null;
          status?: string | null;
          tenant_id?: string | null;
          tipo?: string | null;
          tipo_manutencao?: string | null;
          valor_medidor?: number | null;
        };
        Relationships: [
          {
            foreignKeyName: 'manutencao_frota_conta_pagar_id_fkey';
            columns: ['conta_pagar_id'];
            isOneToOne: false;
            referencedRelation: 'contas_pagar';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'manutencao_frota_estoque_id_fkey';
            columns: ['estoque_id'];
            isOneToOne: false;
            referencedRelation: 'produtos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'manutencao_frota_estoque_id_fkey';
            columns: ['estoque_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_abc_curve';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'manutencao_frota_estoque_id_fkey';
            columns: ['estoque_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_rupture_risk';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'manutencao_frota_estoque_id_fkey';
            columns: ['estoque_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_turnover';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'manutencao_frota_estoque_id_fkey';
            columns: ['estoque_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_valuation_summary';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'manutencao_frota_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'manutencao_frota_fornecedor_id_fkey';
            columns: ['fornecedor_id'];
            isOneToOne: false;
            referencedRelation: 'parceiros';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'manutencao_frota_maquina_id_fkey';
            columns: ['maquina_id'];
            isOneToOne: false;
            referencedRelation: 'maquinas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'manutencao_frota_maquina_id_fkey';
            columns: ['maquina_id'];
            isOneToOne: false;
            referencedRelation: 'vw_frota_custo_maquina';
            referencedColumns: ['maquina_id'];
          },
          {
            foreignKeyName: 'manutencao_frota_plano_id_fkey';
            columns: ['plano_id'];
            isOneToOne: false;
            referencedRelation: 'manutencao_planos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'manutencao_frota_plano_id_fkey';
            columns: ['plano_id'];
            isOneToOne: false;
            referencedRelation: 'vw_frota_plano_preventivo';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'manutencao_frota_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      manutencao_frota_itens: {
        Row: {
          created_at: string;
          created_by: string | null;
          custo_total: number | null;
          custo_unitario: number;
          deposito_id: string;
          fazenda_id: string | null;
          id: string;
          manutencao_id: string;
          movimentacao_id: string | null;
          produto_id: string;
          quantidade: number;
          tenant_id: string;
        };
        ComputedFields: never;
        Insert: {
          created_at?: string;
          created_by?: string | null;
          custo_total?: never;
          custo_unitario?: number;
          deposito_id: string;
          fazenda_id?: string | null;
          id?: string;
          manutencao_id: string;
          movimentacao_id?: string | null;
          produto_id: string;
          quantidade: number;
          tenant_id: string;
        };
        Update: {
          created_at?: string;
          created_by?: string | null;
          custo_total?: never;
          custo_unitario?: number;
          deposito_id?: string;
          fazenda_id?: string | null;
          id?: string;
          manutencao_id?: string;
          movimentacao_id?: string | null;
          produto_id?: string;
          quantidade?: number;
          tenant_id?: string;
        };
        Relationships: [
          {
            foreignKeyName: 'manutencao_frota_itens_deposito_id_fkey';
            columns: ['deposito_id'];
            isOneToOne: false;
            referencedRelation: 'depositos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'manutencao_frota_itens_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'manutencao_frota_itens_manutencao_id_fkey';
            columns: ['manutencao_id'];
            isOneToOne: false;
            referencedRelation: 'manutencao_frota';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'manutencao_frota_itens_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'produtos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'manutencao_frota_itens_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_abc_curve';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'manutencao_frota_itens_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_rupture_risk';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'manutencao_frota_itens_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_turnover';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'manutencao_frota_itens_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_valuation_summary';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'manutencao_frota_itens_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      manutencao_planos: {
        Row: {
          ativo: boolean;
          created_at: string;
          descricao: string;
          fazenda_id: string | null;
          id: string;
          intervalo_dias: number | null;
          intervalo_medidor: number | null;
          maquina_id: string;
          revisao_base: boolean;
          tenant_id: string;
          ultima_data: string | null;
          ultimo_medidor: number;
        };
        ComputedFields: never;
        Insert: {
          ativo?: boolean;
          created_at?: string;
          descricao: string;
          fazenda_id?: string | null;
          id?: string;
          intervalo_dias?: number | null;
          intervalo_medidor?: number | null;
          maquina_id: string;
          revisao_base?: boolean;
          tenant_id: string;
          ultima_data?: string | null;
          ultimo_medidor?: number;
        };
        Update: {
          ativo?: boolean;
          created_at?: string;
          descricao?: string;
          fazenda_id?: string | null;
          id?: string;
          intervalo_dias?: number | null;
          intervalo_medidor?: number | null;
          maquina_id?: string;
          revisao_base?: boolean;
          tenant_id?: string;
          ultima_data?: string | null;
          ultimo_medidor?: number;
        };
        Relationships: [
          {
            foreignKeyName: 'manutencao_planos_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'manutencao_planos_maquina_id_fkey';
            columns: ['maquina_id'];
            isOneToOne: false;
            referencedRelation: 'maquinas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'manutencao_planos_maquina_id_fkey';
            columns: ['maquina_id'];
            isOneToOne: false;
            referencedRelation: 'vw_frota_custo_maquina';
            referencedColumns: ['maquina_id'];
          },
          {
            foreignKeyName: 'manutencao_planos_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      mapas_cotacao: {
        Row: {
          created_at: string | null;
          dados_fornecedores: Json | null;
          fazenda_id: string | null;
          id: string;
          produto_id: string | null;
          quantidade: number | null;
          solicitacao_id: string | null;
          status: string | null;
          tenant_id: string | null;
          unidade: string | null;
        };
        ComputedFields: never;
        Insert: {
          created_at?: string | null;
          dados_fornecedores?: Json | null;
          fazenda_id?: string | null;
          id?: string;
          produto_id?: string | null;
          quantidade?: number | null;
          solicitacao_id?: string | null;
          status?: string | null;
          tenant_id?: string | null;
          unidade?: string | null;
        };
        Update: {
          created_at?: string | null;
          dados_fornecedores?: Json | null;
          fazenda_id?: string | null;
          id?: string;
          produto_id?: string | null;
          quantidade?: number | null;
          solicitacao_id?: string | null;
          status?: string | null;
          tenant_id?: string | null;
          unidade?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'mapas_cotacao_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'mapas_cotacao_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'produtos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'mapas_cotacao_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_abc_curve';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'mapas_cotacao_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_rupture_risk';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'mapas_cotacao_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_turnover';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'mapas_cotacao_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_valuation_summary';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'mapas_cotacao_solicitacao_id_fkey';
            columns: ['solicitacao_id'];
            isOneToOne: false;
            referencedRelation: 'solicitacoes_compra';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'mapas_cotacao_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      maquinas: {
        Row: {
          ano: number | null;
          ano_modelo: number | null;
          capacidade_tanque: number | null;
          chassi: string | null;
          combustivel: string | null;
          consumo_alerta_alto_pct: number;
          consumo_alerta_atencao_pct: number;
          consumo_estimado: number | null;
          created_at: string | null;
          data_proxima_revisao: string | null;
          fazenda_id: string | null;
          hodometro_virtual: number | null;
          horimetro_atual: number | null;
          id: string;
          intervalo_revisao: number | null;
          marca: string | null;
          modelo: string | null;
          nome: string;
          observacoes: string | null;
          patrimonio: string | null;
          peso_operacional: number | null;
          placa: string | null;
          potencia: number | null;
          propriedade: string;
          quilometragem_atual: number | null;
          status: string | null;
          telemetry_id: string | null;
          telemetry_provider: string | null;
          tenant_id: string | null;
          tipo: string | null;
          tipo_medidor: string | null;
          ultimo_medidor_revisao: number | null;
          valor_compra: number | null;
          vida_util_anos: number | null;
        };
        ComputedFields: never;
        Insert: {
          ano?: number | null;
          ano_modelo?: number | null;
          capacidade_tanque?: number | null;
          chassi?: string | null;
          combustivel?: string | null;
          consumo_alerta_alto_pct?: number;
          consumo_alerta_atencao_pct?: number;
          consumo_estimado?: number | null;
          created_at?: string | null;
          data_proxima_revisao?: string | null;
          fazenda_id?: string | null;
          hodometro_virtual?: number | null;
          horimetro_atual?: number | null;
          id?: string;
          intervalo_revisao?: number | null;
          marca?: string | null;
          modelo?: string | null;
          nome: string;
          observacoes?: string | null;
          patrimonio?: string | null;
          peso_operacional?: number | null;
          placa?: string | null;
          potencia?: number | null;
          propriedade?: string;
          quilometragem_atual?: number | null;
          status?: string | null;
          telemetry_id?: string | null;
          telemetry_provider?: string | null;
          tenant_id?: string | null;
          tipo?: string | null;
          tipo_medidor?: string | null;
          ultimo_medidor_revisao?: number | null;
          valor_compra?: number | null;
          vida_util_anos?: number | null;
        };
        Update: {
          ano?: number | null;
          ano_modelo?: number | null;
          capacidade_tanque?: number | null;
          chassi?: string | null;
          combustivel?: string | null;
          consumo_alerta_alto_pct?: number;
          consumo_alerta_atencao_pct?: number;
          consumo_estimado?: number | null;
          created_at?: string | null;
          data_proxima_revisao?: string | null;
          fazenda_id?: string | null;
          hodometro_virtual?: number | null;
          horimetro_atual?: number | null;
          id?: string;
          intervalo_revisao?: number | null;
          marca?: string | null;
          modelo?: string | null;
          nome?: string;
          observacoes?: string | null;
          patrimonio?: string | null;
          peso_operacional?: number | null;
          placa?: string | null;
          potencia?: number | null;
          propriedade?: string;
          quilometragem_atual?: number | null;
          status?: string | null;
          telemetry_id?: string | null;
          telemetry_provider?: string | null;
          tenant_id?: string | null;
          tipo?: string | null;
          tipo_medidor?: string | null;
          ultimo_medidor_revisao?: number | null;
          valor_compra?: number | null;
          vida_util_anos?: number | null;
        };
        Relationships: [
          {
            foreignKeyName: 'maquinas_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'maquinas_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      market_alerts: {
        Row: {
          created_at: string | null;
          created_by: string | null;
          direction: string;
          id: string;
          indicator: string;
          is_active: boolean;
          target_price: number;
          tenant_id: string;
          triggered_at: string | null;
          triggered_date: string | null;
          triggered_value: number | null;
        };
        ComputedFields: never;
        Insert: {
          created_at?: string | null;
          created_by?: string | null;
          direction: string;
          id?: string;
          indicator: string;
          is_active?: boolean;
          target_price: number;
          tenant_id: string;
          triggered_at?: string | null;
          triggered_date?: string | null;
          triggered_value?: number | null;
        };
        Update: {
          created_at?: string | null;
          created_by?: string | null;
          direction?: string;
          id?: string;
          indicator?: string;
          is_active?: boolean;
          target_price?: number;
          tenant_id?: string;
          triggered_at?: string | null;
          triggered_date?: string | null;
          triggered_value?: number | null;
        };
        Relationships: [];
      };
      market_import_logs: {
        Row: {
          details: Json | null;
          error_message: string | null;
          executed_at: string | null;
          id: string;
          indicators_failed: number | null;
          indicators_ok: number | null;
          indicators_skipped: number | null;
          job_name: string;
          status: string;
        };
        ComputedFields: never;
        Insert: {
          details?: Json | null;
          error_message?: string | null;
          executed_at?: string | null;
          id?: string;
          indicators_failed?: number | null;
          indicators_ok?: number | null;
          indicators_skipped?: number | null;
          job_name: string;
          status: string;
        };
        Update: {
          details?: Json | null;
          error_message?: string | null;
          executed_at?: string | null;
          id?: string;
          indicators_failed?: number | null;
          indicators_ok?: number | null;
          indicators_skipped?: number | null;
          job_name?: string;
          status?: string;
        };
        Relationships: [];
      };
      market_ofertas: {
        Row: {
          categoria: string;
          comprador: string;
          created_at: string;
          created_by: string | null;
          data_oferta: string;
          id: string;
          observacao: string | null;
          praca: string | null;
          prazo_dias: number;
          preco: number;
          tenant_id: string;
          unidade: string;
          validade: string | null;
        };
        ComputedFields: never;
        Insert: {
          categoria?: string;
          comprador: string;
          created_at?: string;
          created_by?: string | null;
          data_oferta?: string;
          id?: string;
          observacao?: string | null;
          praca?: string | null;
          prazo_dias?: number;
          preco: number;
          tenant_id: string;
          unidade?: string;
          validade?: string | null;
        };
        Update: {
          categoria?: string;
          comprador?: string;
          created_at?: string;
          created_by?: string | null;
          data_oferta?: string;
          id?: string;
          observacao?: string | null;
          praca?: string | null;
          prazo_dias?: number;
          preco?: number;
          tenant_id?: string;
          unidade?: string;
          validade?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'market_ofertas_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      market_quotes: {
        Row: {
          created_at: string;
          date: string;
          id: string;
          indicator: string;
          value: number;
        };
        ComputedFields: never;
        Insert: {
          created_at?: string;
          date: string;
          id?: string;
          indicator: string;
          value: number;
        };
        Update: {
          created_at?: string;
          date?: string;
          id?: string;
          indicator?: string;
          value?: number;
        };
        Relationships: [];
      };
      movimentacoes_estoque: {
        Row: {
          animal_id: string | null;
          aptidao_id: string | null;
          created_at: string | null;
          custo_total: number | null;
          custo_unitario: number | null;
          data_movimentacao: string;
          data_validade: string | null;
          deleted_at: string | null;
          deposito_id: string | null;
          especie_id: string | null;
          fazenda_id: string | null;
          frete: number | null;
          id: string;
          impostos: number | null;
          lote: string | null;
          lote_pecuario_id: string | null;
          observacao: string | null;
          origem: string | null;
          origem_destino: string | null;
          outras_despesas: number | null;
          produto_id: string | null;
          quantidade: number;
          responsavel: string | null;
          saldo_fifo: number | null;
          seguro: number | null;
          status: string | null;
          tenant_id: string | null;
          tipo: string | null;
        };
        ComputedFields: never;
        Insert: {
          animal_id?: string | null;
          aptidao_id?: string | null;
          created_at?: string | null;
          custo_total?: number | null;
          custo_unitario?: number | null;
          data_movimentacao?: string;
          data_validade?: string | null;
          deleted_at?: string | null;
          deposito_id?: string | null;
          especie_id?: string | null;
          fazenda_id?: string | null;
          frete?: number | null;
          id?: string;
          impostos?: number | null;
          lote?: string | null;
          lote_pecuario_id?: string | null;
          observacao?: string | null;
          origem?: string | null;
          origem_destino?: string | null;
          outras_despesas?: number | null;
          produto_id?: string | null;
          quantidade: number;
          responsavel?: string | null;
          saldo_fifo?: number | null;
          seguro?: number | null;
          status?: string | null;
          tenant_id?: string | null;
          tipo?: string | null;
        };
        Update: {
          animal_id?: string | null;
          aptidao_id?: string | null;
          created_at?: string | null;
          custo_total?: number | null;
          custo_unitario?: number | null;
          data_movimentacao?: string;
          data_validade?: string | null;
          deleted_at?: string | null;
          deposito_id?: string | null;
          especie_id?: string | null;
          fazenda_id?: string | null;
          frete?: number | null;
          id?: string;
          impostos?: number | null;
          lote?: string | null;
          lote_pecuario_id?: string | null;
          observacao?: string | null;
          origem?: string | null;
          origem_destino?: string | null;
          outras_despesas?: number | null;
          produto_id?: string | null;
          quantidade?: number;
          responsavel?: string | null;
          saldo_fifo?: number | null;
          seguro?: number | null;
          status?: string | null;
          tenant_id?: string | null;
          tipo?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'movimentacoes_estoque_animal_id_fkey';
            columns: ['animal_id'];
            isOneToOne: false;
            referencedRelation: 'animais';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'movimentacoes_estoque_animal_id_fkey';
            columns: ['animal_id'];
            isOneToOne: false;
            referencedRelation: 'vw_animais_metricas_dashboard';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'movimentacoes_estoque_animal_id_fkey';
            columns: ['animal_id'];
            isOneToOne: false;
            referencedRelation: 'vw_custeio_cabeca_diario';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'movimentacoes_estoque_deposito_id_fkey';
            columns: ['deposito_id'];
            isOneToOne: false;
            referencedRelation: 'depositos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'movimentacoes_estoque_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'movimentacoes_estoque_lote_pecuario_id_fkey';
            columns: ['lote_pecuario_id'];
            isOneToOne: false;
            referencedRelation: 'lotes';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'movimentacoes_estoque_lote_pecuario_id_fkey';
            columns: ['lote_pecuario_id'];
            isOneToOne: false;
            referencedRelation: 'vw_lotes_simulador';
            referencedColumns: ['lote_id'];
          },
          {
            foreignKeyName: 'movimentacoes_estoque_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'produtos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'movimentacoes_estoque_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_abc_curve';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'movimentacoes_estoque_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_rupture_risk';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'movimentacoes_estoque_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_turnover';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'movimentacoes_estoque_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_valuation_summary';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'movimentacoes_estoque_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      movimentacoes_lote_detalhe: {
        Row: {
          id: string;
          lote: string;
          movimentacao_id: string;
          produto_id: string;
          quantidade: number;
        };
        ComputedFields: never;
        Insert: {
          id?: string;
          lote: string;
          movimentacao_id: string;
          produto_id: string;
          quantidade: number;
        };
        Update: {
          id?: string;
          lote?: string;
          movimentacao_id?: string;
          produto_id?: string;
          quantidade?: number;
        };
        Relationships: [
          {
            foreignKeyName: 'movimentacoes_lote_detalhe_movimentacao_id_fkey';
            columns: ['movimentacao_id'];
            isOneToOne: false;
            referencedRelation: 'movimentacoes_estoque';
            referencedColumns: ['id'];
          },
        ];
      };
      movimentos_bancarios: {
        Row: {
          conta_bancaria_id: string;
          created_at: string;
          data: string;
          descricao: string;
          estorno_de: string | null;
          id: string;
          origem: string;
          tenant_id: string;
          tipo: string;
          titulo_id: string | null;
          titulo_tipo: string | null;
          usuario_id: string | null;
          valor: number;
        };
        ComputedFields: never;
        Insert: {
          conta_bancaria_id: string;
          created_at?: string;
          data: string;
          descricao: string;
          estorno_de?: string | null;
          id?: string;
          origem: string;
          tenant_id: string;
          tipo: string;
          titulo_id?: string | null;
          titulo_tipo?: string | null;
          usuario_id?: string | null;
          valor: number;
        };
        Update: {
          conta_bancaria_id?: string;
          created_at?: string;
          data?: string;
          descricao?: string;
          estorno_de?: string | null;
          id?: string;
          origem?: string;
          tenant_id?: string;
          tipo?: string;
          titulo_id?: string | null;
          titulo_tipo?: string | null;
          usuario_id?: string | null;
          valor?: number;
        };
        Relationships: [
          {
            foreignKeyName: 'movimentos_bancarios_conta_bancaria_id_fkey';
            columns: ['conta_bancaria_id'];
            isOneToOne: false;
            referencedRelation: 'contas_bancarias';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'movimentos_bancarios_estorno_de_fkey';
            columns: ['estorno_de'];
            isOneToOne: false;
            referencedRelation: 'movimentos_bancarios';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'movimentos_bancarios_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      nota_fiscal_itens: {
        Row: {
          created_at: string | null;
          deposito_id: string | null;
          id: string;
          ncm: string | null;
          nota_fiscal_id: string;
          preco_unitario: number;
          produto_id: string | null;
          quantidade: number;
          tenant_id: string;
          total: number;
        };
        ComputedFields: never;
        Insert: {
          created_at?: string | null;
          deposito_id?: string | null;
          id?: string;
          ncm?: string | null;
          nota_fiscal_id: string;
          preco_unitario?: number;
          produto_id?: string | null;
          quantidade?: number;
          tenant_id: string;
          total?: number;
        };
        Update: {
          created_at?: string | null;
          deposito_id?: string | null;
          id?: string;
          ncm?: string | null;
          nota_fiscal_id?: string;
          preco_unitario?: number;
          produto_id?: string | null;
          quantidade?: number;
          tenant_id?: string;
          total?: number;
        };
        Relationships: [
          {
            foreignKeyName: 'nota_fiscal_itens_deposito_id_fkey';
            columns: ['deposito_id'];
            isOneToOne: false;
            referencedRelation: 'depositos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'nota_fiscal_itens_nota_fiscal_id_fkey';
            columns: ['nota_fiscal_id'];
            isOneToOne: false;
            referencedRelation: 'notas_fiscais';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'nota_fiscal_itens_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'produtos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'nota_fiscal_itens_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_abc_curve';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'nota_fiscal_itens_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_rupture_risk';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'nota_fiscal_itens_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_turnover';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'nota_fiscal_itens_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_valuation_summary';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'nota_fiscal_itens_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      notas_entrada: {
        Row: {
          centro_custo: string | null;
          chave_xml: string | null;
          cofins_retido: number | null;
          created_at: string | null;
          csll_retido: number | null;
          data_emissao: string | null;
          data_entrada: string | null;
          desconto: number;
          fazenda_id: string | null;
          fornecedor_id: string | null;
          frete: number;
          funrural_aliquota: number;
          funrural_retido: number;
          id: string;
          impostos_xml: Json | null;
          inss_retido: number | null;
          irrf_retido: number | null;
          iss_retido: number | null;
          modelo_fiscal: string | null;
          numero_nota: string;
          observacoes: string | null;
          outras_despesas: number;
          pedido_id: string | null;
          pis_retido: number | null;
          serie: string | null;
          tenant_id: string | null;
          valor_liquido: number | null;
          valor_total: number | null;
        };
        ComputedFields: never;
        Insert: {
          centro_custo?: string | null;
          chave_xml?: string | null;
          cofins_retido?: number | null;
          created_at?: string | null;
          csll_retido?: number | null;
          data_emissao?: string | null;
          data_entrada?: string | null;
          desconto?: number;
          fazenda_id?: string | null;
          fornecedor_id?: string | null;
          frete?: number;
          funrural_aliquota?: number;
          funrural_retido?: number;
          id?: string;
          impostos_xml?: Json | null;
          inss_retido?: number | null;
          irrf_retido?: number | null;
          iss_retido?: number | null;
          modelo_fiscal?: string | null;
          numero_nota: string;
          observacoes?: string | null;
          outras_despesas?: number;
          pedido_id?: string | null;
          pis_retido?: number | null;
          serie?: string | null;
          tenant_id?: string | null;
          valor_liquido?: number | null;
          valor_total?: number | null;
        };
        Update: {
          centro_custo?: string | null;
          chave_xml?: string | null;
          cofins_retido?: number | null;
          created_at?: string | null;
          csll_retido?: number | null;
          data_emissao?: string | null;
          data_entrada?: string | null;
          desconto?: number;
          fazenda_id?: string | null;
          fornecedor_id?: string | null;
          frete?: number;
          funrural_aliquota?: number;
          funrural_retido?: number;
          id?: string;
          impostos_xml?: Json | null;
          inss_retido?: number | null;
          irrf_retido?: number | null;
          iss_retido?: number | null;
          modelo_fiscal?: string | null;
          numero_nota?: string;
          observacoes?: string | null;
          outras_despesas?: number;
          pedido_id?: string | null;
          pis_retido?: number | null;
          serie?: string | null;
          tenant_id?: string | null;
          valor_liquido?: number | null;
          valor_total?: number | null;
        };
        Relationships: [
          {
            foreignKeyName: 'notas_entrada_fornecedor_id_fkey';
            columns: ['fornecedor_id'];
            isOneToOne: false;
            referencedRelation: 'parceiros';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'notas_entrada_pedido_id_fkey';
            columns: ['pedido_id'];
            isOneToOne: false;
            referencedRelation: 'pedidos_compra';
            referencedColumns: ['id'];
          },
        ];
      };
      notas_entrada_itens: {
        Row: {
          created_at: string;
          custo_unitario_estoque: number;
          data_validade: string | null;
          deposito_id: string | null;
          desconto: number;
          descricao: string | null;
          despesa_adicional: number;
          embalagem_fator: number;
          id: string;
          impostos_xml: Json | null;
          is_storable: boolean;
          lote: string | null;
          nota_id: string;
          preco_unitario: number;
          produto_id: string | null;
          quantidade: number;
          quantidade_estoque: number;
          tenant_id: string;
          unidade: string | null;
          valor_total: number;
        };
        ComputedFields: never;
        Insert: {
          created_at?: string;
          custo_unitario_estoque?: number;
          data_validade?: string | null;
          deposito_id?: string | null;
          desconto?: number;
          descricao?: string | null;
          despesa_adicional?: number;
          embalagem_fator?: number;
          id?: string;
          impostos_xml?: Json | null;
          is_storable?: boolean;
          lote?: string | null;
          nota_id: string;
          preco_unitario?: number;
          produto_id?: string | null;
          quantidade: number;
          quantidade_estoque: number;
          tenant_id: string;
          unidade?: string | null;
          valor_total?: number;
        };
        Update: {
          created_at?: string;
          custo_unitario_estoque?: number;
          data_validade?: string | null;
          deposito_id?: string | null;
          desconto?: number;
          descricao?: string | null;
          despesa_adicional?: number;
          embalagem_fator?: number;
          id?: string;
          impostos_xml?: Json | null;
          is_storable?: boolean;
          lote?: string | null;
          nota_id?: string;
          preco_unitario?: number;
          produto_id?: string | null;
          quantidade?: number;
          quantidade_estoque?: number;
          tenant_id?: string;
          unidade?: string | null;
          valor_total?: number;
        };
        Relationships: [
          {
            foreignKeyName: 'notas_entrada_itens_deposito_id_fkey';
            columns: ['deposito_id'];
            isOneToOne: false;
            referencedRelation: 'depositos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'notas_entrada_itens_nota_id_fkey';
            columns: ['nota_id'];
            isOneToOne: false;
            referencedRelation: 'notas_entrada';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'notas_entrada_itens_nota_id_fkey';
            columns: ['nota_id'];
            isOneToOne: false;
            referencedRelation: 'vw_creditos_fiscais_compras';
            referencedColumns: ['nota_id'];
          },
          {
            foreignKeyName: 'notas_entrada_itens_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'produtos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'notas_entrada_itens_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_abc_curve';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'notas_entrada_itens_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_rupture_risk';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'notas_entrada_itens_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_turnover';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'notas_entrada_itens_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_valuation_summary';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'notas_entrada_itens_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      notas_fiscais: {
        Row: {
          chave_acesso: string | null;
          company_id: string | null;
          created_at: string | null;
          data_emissao: string | null;
          data_entrada: string | null;
          id: string;
          numero_nota: string | null;
          parceiro_id: string | null;
          serie: string | null;
          status: string | null;
          tenant_id: string;
          tipo: string;
          updated_at: string | null;
          valor_total: number | null;
          xml_raw: string | null;
        };
        ComputedFields: never;
        Insert: {
          chave_acesso?: string | null;
          company_id?: string | null;
          created_at?: string | null;
          data_emissao?: string | null;
          data_entrada?: string | null;
          id?: string;
          numero_nota?: string | null;
          parceiro_id?: string | null;
          serie?: string | null;
          status?: string | null;
          tenant_id: string;
          tipo: string;
          updated_at?: string | null;
          valor_total?: number | null;
          xml_raw?: string | null;
        };
        Update: {
          chave_acesso?: string | null;
          company_id?: string | null;
          created_at?: string | null;
          data_emissao?: string | null;
          data_entrada?: string | null;
          id?: string;
          numero_nota?: string | null;
          parceiro_id?: string | null;
          serie?: string | null;
          status?: string | null;
          tenant_id?: string;
          tipo?: string;
          updated_at?: string | null;
          valor_total?: number | null;
          xml_raw?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'notas_fiscais_company_id_fkey';
            columns: ['company_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'notas_fiscais_parceiro_id_fkey';
            columns: ['parceiro_id'];
            isOneToOne: false;
            referencedRelation: 'parceiros';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'notas_fiscais_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      notas_saida: {
        Row: {
          ambiente_fiscal: string | null;
          cancelada_em: string | null;
          cancelamento_motivo: string | null;
          cancelamento_protocolo: string | null;
          cfop: string | null;
          chave_acesso: string | null;
          cliente_id: string | null;
          cofins_retido: number | null;
          contrato_id: string | null;
          created_at: string | null;
          csll_retido: number | null;
          danfe_url: string | null;
          data_autorizacao: string | null;
          data_emissao: string | null;
          estado_fiscal: string;
          fazenda_id: string | null;
          fiscal_mensagem: string | null;
          funrural_retido: number;
          id: string;
          inss_retido: number | null;
          irrf_retido: number | null;
          iss_retido: number | null;
          modelo_fiscal: string | null;
          natureza_operacao: string | null;
          numero_nota: string;
          observacoes: string | null;
          pedido_id: string | null;
          pis_retido: number | null;
          protocolo_sefaz: string | null;
          provedor_fiscal: string | null;
          provedor_referencia: string | null;
          romaneio_id: string | null;
          serie: string | null;
          status: string | null;
          tenant_id: string | null;
          transportadora: string | null;
          valor_liquido: number | null;
          valor_total: number | null;
          xml_url: string | null;
        };
        ComputedFields: never;
        Insert: {
          ambiente_fiscal?: string | null;
          cancelada_em?: string | null;
          cancelamento_motivo?: string | null;
          cancelamento_protocolo?: string | null;
          cfop?: string | null;
          chave_acesso?: string | null;
          cliente_id?: string | null;
          cofins_retido?: number | null;
          contrato_id?: string | null;
          created_at?: string | null;
          csll_retido?: number | null;
          danfe_url?: string | null;
          data_autorizacao?: string | null;
          data_emissao?: string | null;
          estado_fiscal?: string;
          fazenda_id?: string | null;
          fiscal_mensagem?: string | null;
          funrural_retido?: number;
          id?: string;
          inss_retido?: number | null;
          irrf_retido?: number | null;
          iss_retido?: number | null;
          modelo_fiscal?: string | null;
          natureza_operacao?: string | null;
          numero_nota: string;
          observacoes?: string | null;
          pedido_id?: string | null;
          pis_retido?: number | null;
          protocolo_sefaz?: string | null;
          provedor_fiscal?: string | null;
          provedor_referencia?: string | null;
          romaneio_id?: string | null;
          serie?: string | null;
          status?: string | null;
          tenant_id?: string | null;
          transportadora?: string | null;
          valor_liquido?: number | null;
          valor_total?: number | null;
          xml_url?: string | null;
        };
        Update: {
          ambiente_fiscal?: string | null;
          cancelada_em?: string | null;
          cancelamento_motivo?: string | null;
          cancelamento_protocolo?: string | null;
          cfop?: string | null;
          chave_acesso?: string | null;
          cliente_id?: string | null;
          cofins_retido?: number | null;
          contrato_id?: string | null;
          created_at?: string | null;
          csll_retido?: number | null;
          danfe_url?: string | null;
          data_autorizacao?: string | null;
          data_emissao?: string | null;
          estado_fiscal?: string;
          fazenda_id?: string | null;
          fiscal_mensagem?: string | null;
          funrural_retido?: number;
          id?: string;
          inss_retido?: number | null;
          irrf_retido?: number | null;
          iss_retido?: number | null;
          modelo_fiscal?: string | null;
          natureza_operacao?: string | null;
          numero_nota?: string;
          observacoes?: string | null;
          pedido_id?: string | null;
          pis_retido?: number | null;
          protocolo_sefaz?: string | null;
          provedor_fiscal?: string | null;
          provedor_referencia?: string | null;
          romaneio_id?: string | null;
          serie?: string | null;
          status?: string | null;
          tenant_id?: string | null;
          transportadora?: string | null;
          valor_liquido?: number | null;
          valor_total?: number | null;
          xml_url?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'notas_saida_cliente_id_fkey';
            columns: ['cliente_id'];
            isOneToOne: false;
            referencedRelation: 'parceiros';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'notas_saida_contrato_id_fkey';
            columns: ['contrato_id'];
            isOneToOne: false;
            referencedRelation: 'contratos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'notas_saida_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'notas_saida_pedido_id_fkey';
            columns: ['pedido_id'];
            isOneToOne: false;
            referencedRelation: 'pedidos_venda';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'notas_saida_romaneio_id_fkey';
            columns: ['romaneio_id'];
            isOneToOne: false;
            referencedRelation: 'romaneios';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'notas_saida_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      notas_saida_eventos: {
        Row: {
          created_at: string;
          criado_por: string | null;
          id: string;
          justificativa: string | null;
          nota_id: string;
          protocolo: string | null;
          sequencia: number;
          tenant_id: string;
          tipo: string;
          xml_url: string | null;
        };
        ComputedFields: never;
        Insert: {
          created_at?: string;
          criado_por?: string | null;
          id?: string;
          justificativa?: string | null;
          nota_id: string;
          protocolo?: string | null;
          sequencia?: number;
          tenant_id: string;
          tipo: string;
          xml_url?: string | null;
        };
        Update: {
          created_at?: string;
          criado_por?: string | null;
          id?: string;
          justificativa?: string | null;
          nota_id?: string;
          protocolo?: string | null;
          sequencia?: number;
          tenant_id?: string;
          tipo?: string;
          xml_url?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'notas_saida_eventos_nota_id_fkey';
            columns: ['nota_id'];
            isOneToOne: false;
            referencedRelation: 'notas_saida';
            referencedColumns: ['id'];
          },
        ];
      };
      notas_saida_itens: {
        Row: {
          created_at: string | null;
          deposito_id: string | null;
          desconto: number;
          descricao: string | null;
          despesa_adicional: number;
          id: string;
          ncm: string | null;
          nota_id: string;
          preco_unitario: number;
          produto_id: string | null;
          quantidade: number;
          tenant_id: string;
          total: number;
          unidade: string | null;
        };
        ComputedFields: never;
        Insert: {
          created_at?: string | null;
          deposito_id?: string | null;
          desconto?: number;
          descricao?: string | null;
          despesa_adicional?: number;
          id?: string;
          ncm?: string | null;
          nota_id: string;
          preco_unitario?: number;
          produto_id?: string | null;
          quantidade: number;
          tenant_id: string;
          total?: number;
          unidade?: string | null;
        };
        Update: {
          created_at?: string | null;
          deposito_id?: string | null;
          desconto?: number;
          descricao?: string | null;
          despesa_adicional?: number;
          id?: string;
          ncm?: string | null;
          nota_id?: string;
          preco_unitario?: number;
          produto_id?: string | null;
          quantidade?: number;
          tenant_id?: string;
          total?: number;
          unidade?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'notas_saida_itens_deposito_id_fkey';
            columns: ['deposito_id'];
            isOneToOne: false;
            referencedRelation: 'depositos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'notas_saida_itens_nota_id_fkey';
            columns: ['nota_id'];
            isOneToOne: false;
            referencedRelation: 'notas_saida';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'notas_saida_itens_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'produtos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'notas_saida_itens_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_abc_curve';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'notas_saida_itens_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_rupture_risk';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'notas_saida_itens_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_turnover';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'notas_saida_itens_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_valuation_summary';
            referencedColumns: ['produto_id'];
          },
        ];
      };
      nutricao_animais: {
        Row: {
          animal_id: string | null;
          aptidao_id: string | null;
          created_at: string | null;
          data_consumo: string | null;
          deposito_id: string | null;
          dieta_id: string | null;
          especie_id: string | null;
          fase: string | null;
          fazenda_id: string | null;
          id: string;
          lote_id: string | null;
          quantidade_kg: number | null;
          tenant_id: string | null;
          trato_id: string | null;
          valor_total_consumido: number | null;
          valor_unitario_kg: number | null;
        };
        ComputedFields: never;
        Insert: {
          animal_id?: string | null;
          aptidao_id?: string | null;
          created_at?: string | null;
          data_consumo?: string | null;
          deposito_id?: string | null;
          dieta_id?: string | null;
          especie_id?: string | null;
          fase?: string | null;
          fazenda_id?: string | null;
          id?: string;
          lote_id?: string | null;
          quantidade_kg?: number | null;
          tenant_id?: string | null;
          trato_id?: string | null;
          valor_total_consumido?: number | null;
          valor_unitario_kg?: number | null;
        };
        Update: {
          animal_id?: string | null;
          aptidao_id?: string | null;
          created_at?: string | null;
          data_consumo?: string | null;
          deposito_id?: string | null;
          dieta_id?: string | null;
          especie_id?: string | null;
          fase?: string | null;
          fazenda_id?: string | null;
          id?: string;
          lote_id?: string | null;
          quantidade_kg?: number | null;
          tenant_id?: string | null;
          trato_id?: string | null;
          valor_total_consumido?: number | null;
          valor_unitario_kg?: number | null;
        };
        Relationships: [
          {
            foreignKeyName: 'nutricao_animais_animal_id_fkey';
            columns: ['animal_id'];
            isOneToOne: false;
            referencedRelation: 'animais';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'nutricao_animais_animal_id_fkey';
            columns: ['animal_id'];
            isOneToOne: false;
            referencedRelation: 'vw_animais_metricas_dashboard';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'nutricao_animais_animal_id_fkey';
            columns: ['animal_id'];
            isOneToOne: false;
            referencedRelation: 'vw_custeio_cabeca_diario';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'nutricao_animais_deposito_id_fkey';
            columns: ['deposito_id'];
            isOneToOne: false;
            referencedRelation: 'depositos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'nutricao_animais_dieta_id_fkey';
            columns: ['dieta_id'];
            isOneToOne: false;
            referencedRelation: 'dietas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'nutricao_animais_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'nutricao_animais_lote_id_fkey';
            columns: ['lote_id'];
            isOneToOne: false;
            referencedRelation: 'lotes';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'nutricao_animais_lote_id_fkey';
            columns: ['lote_id'];
            isOneToOne: false;
            referencedRelation: 'vw_lotes_simulador';
            referencedColumns: ['lote_id'];
          },
          {
            foreignKeyName: 'nutricao_animais_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      nutricao_estornos: {
        Row: {
          estornado_em: string;
          estornado_por: string | null;
          fazenda_id: string | null;
          id: string;
          motivo: string;
          snapshot: NonNullable<Json>;
          tenant_id: string;
          trato_id: string;
        };
        ComputedFields: never;
        Insert: {
          estornado_em?: string;
          estornado_por?: string | null;
          fazenda_id?: string | null;
          id?: string;
          motivo: string;
          snapshot: NonNullable<Json>;
          tenant_id: string;
          trato_id: string;
        };
        Update: {
          estornado_em?: string;
          estornado_por?: string | null;
          fazenda_id?: string | null;
          id?: string;
          motivo?: string;
          snapshot?: NonNullable<Json>;
          tenant_id?: string;
          trato_id?: string;
        };
        Relationships: [];
      };
      nutricao_idempotencia: {
        Row: {
          chave: string;
          created_at: string;
          resultado: Json | null;
          tenant_id: string;
        };
        ComputedFields: never;
        Insert: {
          chave: string;
          created_at?: string;
          resultado?: Json | null;
          tenant_id: string;
        };
        Update: {
          chave?: string;
          created_at?: string;
          resultado?: Json | null;
          tenant_id?: string;
        };
        Relationships: [];
      };
      operacao_idempotencia: {
        Row: {
          chave: string;
          created_at: string;
          operacao: string;
          resultado: Json | null;
          tenant_id: string;
        };
        ComputedFields: never;
        Insert: {
          chave: string;
          created_at?: string;
          operacao: string;
          resultado?: Json | null;
          tenant_id: string;
        };
        Update: {
          chave?: string;
          created_at?: string;
          operacao?: string;
          resultado?: Json | null;
          tenant_id?: string;
        };
        Relationships: [];
      };
      parceiros: {
        Row: {
          anonimizado_em: string | null;
          bairro: string | null;
          car: string | null;
          categoria_id: string | null;
          cep: string | null;
          cidade: string | null;
          cnpj_cpf: string | null;
          complemento: string | null;
          condicao_pagamento: string | null;
          contato: string | null;
          created_at: string | null;
          email: string | null;
          estado: string | null;
          fantasia: string | null;
          fazendas_vinculadas: string[] | null;
          id: string;
          inscricao_estadual: string | null;
          inscricao_municipal: string | null;
          is_customer: boolean | null;
          is_global: boolean | null;
          is_supplier: boolean | null;
          limite_credito: number | null;
          logradouro: string | null;
          motivo_status: string | null;
          nome: string;
          numero: string | null;
          pais: string | null;
          prazo_entrega_dias: number | null;
          produtor_rural: boolean;
          status: string | null;
          status_alterado_em: string | null;
          telefone: string | null;
          tenant_id: string | null;
          tipo_logradouro: string | null;
          tipo_pessoa: string | null;
          tipos_fornecimento: string[];
          updated_at: string | null;
        };
        ComputedFields: never;
        Insert: {
          anonimizado_em?: string | null;
          bairro?: string | null;
          car?: string | null;
          categoria_id?: string | null;
          cep?: string | null;
          cidade?: string | null;
          cnpj_cpf?: string | null;
          complemento?: string | null;
          condicao_pagamento?: string | null;
          contato?: string | null;
          created_at?: string | null;
          email?: string | null;
          estado?: string | null;
          fantasia?: string | null;
          fazendas_vinculadas?: string[] | null;
          id?: string;
          inscricao_estadual?: string | null;
          inscricao_municipal?: string | null;
          is_customer?: boolean | null;
          is_global?: boolean | null;
          is_supplier?: boolean | null;
          limite_credito?: number | null;
          logradouro?: string | null;
          motivo_status?: string | null;
          nome: string;
          numero?: string | null;
          pais?: string | null;
          prazo_entrega_dias?: number | null;
          produtor_rural?: boolean;
          status?: string | null;
          status_alterado_em?: string | null;
          telefone?: string | null;
          tenant_id?: string | null;
          tipo_logradouro?: string | null;
          tipo_pessoa?: string | null;
          tipos_fornecimento?: string[];
          updated_at?: string | null;
        };
        Update: {
          anonimizado_em?: string | null;
          bairro?: string | null;
          car?: string | null;
          categoria_id?: string | null;
          cep?: string | null;
          cidade?: string | null;
          cnpj_cpf?: string | null;
          complemento?: string | null;
          condicao_pagamento?: string | null;
          contato?: string | null;
          created_at?: string | null;
          email?: string | null;
          estado?: string | null;
          fantasia?: string | null;
          fazendas_vinculadas?: string[] | null;
          id?: string;
          inscricao_estadual?: string | null;
          inscricao_municipal?: string | null;
          is_customer?: boolean | null;
          is_global?: boolean | null;
          is_supplier?: boolean | null;
          limite_credito?: number | null;
          logradouro?: string | null;
          motivo_status?: string | null;
          nome?: string;
          numero?: string | null;
          pais?: string | null;
          prazo_entrega_dias?: number | null;
          produtor_rural?: boolean;
          status?: string | null;
          status_alterado_em?: string | null;
          telefone?: string | null;
          tenant_id?: string | null;
          tipo_logradouro?: string | null;
          tipo_pessoa?: string | null;
          tipos_fornecimento?: string[];
          updated_at?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'parceiros_categoria_id_fkey';
            columns: ['categoria_id'];
            isOneToOne: false;
            referencedRelation: 'categorias_sistema';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'parceiros_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      pasto_movimentacoes: {
        Row: {
          animal_id: string;
          created_at: string;
          data_entrada: string | null;
          data_saida: string | null;
          fazenda_id: string | null;
          id: string;
          motivo: string | null;
          pasto_destino_id: string | null;
          pasto_origem_id: string | null;
          tenant_id: string;
          user_id: string | null;
        };
        ComputedFields: never;
        Insert: {
          animal_id: string;
          created_at?: string;
          data_entrada?: string | null;
          data_saida?: string | null;
          fazenda_id?: string | null;
          id?: string;
          motivo?: string | null;
          pasto_destino_id?: string | null;
          pasto_origem_id?: string | null;
          tenant_id: string;
          user_id?: string | null;
        };
        Update: {
          animal_id?: string;
          created_at?: string;
          data_entrada?: string | null;
          data_saida?: string | null;
          fazenda_id?: string | null;
          id?: string;
          motivo?: string | null;
          pasto_destino_id?: string | null;
          pasto_origem_id?: string | null;
          tenant_id?: string;
          user_id?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'pasto_movimentacoes_animal_id_fkey';
            columns: ['animal_id'];
            isOneToOne: false;
            referencedRelation: 'animais';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'pasto_movimentacoes_animal_id_fkey';
            columns: ['animal_id'];
            isOneToOne: false;
            referencedRelation: 'vw_animais_metricas_dashboard';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'pasto_movimentacoes_animal_id_fkey';
            columns: ['animal_id'];
            isOneToOne: false;
            referencedRelation: 'vw_custeio_cabeca_diario';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'pasto_movimentacoes_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'pasto_movimentacoes_pasto_destino_id_fkey';
            columns: ['pasto_destino_id'];
            isOneToOne: false;
            referencedRelation: 'pastos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'pasto_movimentacoes_pasto_origem_id_fkey';
            columns: ['pasto_origem_id'];
            isOneToOne: false;
            referencedRelation: 'pastos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'pasto_movimentacoes_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      pastos: {
        Row: {
          agua: string | null;
          aptidao_id: string | null;
          area: number | null;
          capacidade_ua: number | null;
          carencia_ate: string | null;
          coordenadas: string | null;
          created_at: string | null;
          custo_formacao_ha: number | null;
          custo_manutencao_ha_ano: number | null;
          data_diferimento: string | null;
          data_inicio_rotacao: string | null;
          data_ultima_fertilizacao: string | null;
          deleted_at: string | null;
          dias_descanso: number | null;
          dias_ocupacao: number | null;
          especie_id: string | null;
          estado_cerca: string | null;
          fazenda_id: string | null;
          id: string;
          nivel_degradacao: number | null;
          nome: string;
          num_piquetes: number | null;
          observacoes: string | null;
          plantas_daninhas: string | null;
          poligono: Json | null;
          sistema_pastejo: string | null;
          sombreamento: string | null;
          status: string | null;
          tenant_id: string | null;
          tipo_capim: string | null;
          tipo_solo: string | null;
          topografia: string | null;
        };
        ComputedFields: never;
        Insert: {
          agua?: string | null;
          aptidao_id?: string | null;
          area?: number | null;
          capacidade_ua?: number | null;
          carencia_ate?: string | null;
          coordenadas?: string | null;
          created_at?: string | null;
          custo_formacao_ha?: number | null;
          custo_manutencao_ha_ano?: number | null;
          data_diferimento?: string | null;
          data_inicio_rotacao?: string | null;
          data_ultima_fertilizacao?: string | null;
          deleted_at?: string | null;
          dias_descanso?: number | null;
          dias_ocupacao?: number | null;
          especie_id?: string | null;
          estado_cerca?: string | null;
          fazenda_id?: string | null;
          id?: string;
          nivel_degradacao?: number | null;
          nome: string;
          num_piquetes?: number | null;
          observacoes?: string | null;
          plantas_daninhas?: string | null;
          poligono?: Json | null;
          sistema_pastejo?: string | null;
          sombreamento?: string | null;
          status?: string | null;
          tenant_id?: string | null;
          tipo_capim?: string | null;
          tipo_solo?: string | null;
          topografia?: string | null;
        };
        Update: {
          agua?: string | null;
          aptidao_id?: string | null;
          area?: number | null;
          capacidade_ua?: number | null;
          carencia_ate?: string | null;
          coordenadas?: string | null;
          created_at?: string | null;
          custo_formacao_ha?: number | null;
          custo_manutencao_ha_ano?: number | null;
          data_diferimento?: string | null;
          data_inicio_rotacao?: string | null;
          data_ultima_fertilizacao?: string | null;
          deleted_at?: string | null;
          dias_descanso?: number | null;
          dias_ocupacao?: number | null;
          especie_id?: string | null;
          estado_cerca?: string | null;
          fazenda_id?: string | null;
          id?: string;
          nivel_degradacao?: number | null;
          nome?: string;
          num_piquetes?: number | null;
          observacoes?: string | null;
          plantas_daninhas?: string | null;
          poligono?: Json | null;
          sistema_pastejo?: string | null;
          sombreamento?: string | null;
          status?: string | null;
          tenant_id?: string | null;
          tipo_capim?: string | null;
          tipo_solo?: string | null;
          topografia?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'pastos_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'pastos_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      pedidos_compra: {
        Row: {
          cotacao_id: string | null;
          created_at: string | null;
          data_pedido: string;
          desconto: number;
          fazenda_id: string | null;
          forma_pagamento: string | null;
          fornecedor_id: string | null;
          frete_tipo: string | null;
          frete_valor: number;
          id: string;
          itens: NonNullable<Json>;
          numero_pedido: string;
          observacoes: string | null;
          previsao_entrega: string | null;
          solicitacao_id: string | null;
          status: string | null;
          tenant_id: string | null;
          valor_total: number | null;
        };
        ComputedFields: never;
        Insert: {
          cotacao_id?: string | null;
          created_at?: string | null;
          data_pedido?: string;
          desconto?: number;
          fazenda_id?: string | null;
          forma_pagamento?: string | null;
          fornecedor_id?: string | null;
          frete_tipo?: string | null;
          frete_valor?: number;
          id?: string;
          itens?: NonNullable<Json>;
          numero_pedido: string;
          observacoes?: string | null;
          previsao_entrega?: string | null;
          solicitacao_id?: string | null;
          status?: string | null;
          tenant_id?: string | null;
          valor_total?: number | null;
        };
        Update: {
          cotacao_id?: string | null;
          created_at?: string | null;
          data_pedido?: string;
          desconto?: number;
          fazenda_id?: string | null;
          forma_pagamento?: string | null;
          fornecedor_id?: string | null;
          frete_tipo?: string | null;
          frete_valor?: number;
          id?: string;
          itens?: NonNullable<Json>;
          numero_pedido?: string;
          observacoes?: string | null;
          previsao_entrega?: string | null;
          solicitacao_id?: string | null;
          status?: string | null;
          tenant_id?: string | null;
          valor_total?: number | null;
        };
        Relationships: [
          {
            foreignKeyName: 'fk_pedidos_compra_fornecedor';
            columns: ['fornecedor_id'];
            isOneToOne: false;
            referencedRelation: 'parceiros';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'pedidos_compra_cotacao_id_fkey';
            columns: ['cotacao_id'];
            isOneToOne: false;
            referencedRelation: 'mapas_cotacao';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'pedidos_compra_solicitacao_id_fkey';
            columns: ['solicitacao_id'];
            isOneToOne: false;
            referencedRelation: 'solicitacoes_compra';
            referencedColumns: ['id'];
          },
        ];
      };
      pedidos_venda: {
        Row: {
          cliente_id: string | null;
          comissao_percentual: number | null;
          contrato_id: string | null;
          created_at: string | null;
          data_entrega_prevista: string | null;
          data_pedido: string;
          fazenda_id: string | null;
          forma_pagamento: string | null;
          id: string;
          numero_gta: string | null;
          numero_pedido: string;
          observacoes: string | null;
          placa_veiculo: string | null;
          produto_id: string | null;
          quantidade: number | null;
          romaneio_id: string | null;
          status: string | null;
          tenant_id: string | null;
          transportadora: string | null;
          unidade: string | null;
          updated_at: string | null;
          valor_total: number | null;
        };
        ComputedFields: never;
        Insert: {
          cliente_id?: string | null;
          comissao_percentual?: number | null;
          contrato_id?: string | null;
          created_at?: string | null;
          data_entrega_prevista?: string | null;
          data_pedido?: string;
          fazenda_id?: string | null;
          forma_pagamento?: string | null;
          id?: string;
          numero_gta?: string | null;
          numero_pedido: string;
          observacoes?: string | null;
          placa_veiculo?: string | null;
          produto_id?: string | null;
          quantidade?: number | null;
          romaneio_id?: string | null;
          status?: string | null;
          tenant_id?: string | null;
          transportadora?: string | null;
          unidade?: string | null;
          updated_at?: string | null;
          valor_total?: number | null;
        };
        Update: {
          cliente_id?: string | null;
          comissao_percentual?: number | null;
          contrato_id?: string | null;
          created_at?: string | null;
          data_entrega_prevista?: string | null;
          data_pedido?: string;
          fazenda_id?: string | null;
          forma_pagamento?: string | null;
          id?: string;
          numero_gta?: string | null;
          numero_pedido?: string;
          observacoes?: string | null;
          placa_veiculo?: string | null;
          produto_id?: string | null;
          quantidade?: number | null;
          romaneio_id?: string | null;
          status?: string | null;
          tenant_id?: string | null;
          transportadora?: string | null;
          unidade?: string | null;
          updated_at?: string | null;
          valor_total?: number | null;
        };
        Relationships: [
          {
            foreignKeyName: 'pedidos_venda_cliente_id_fkey';
            columns: ['cliente_id'];
            isOneToOne: false;
            referencedRelation: 'parceiros';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'pedidos_venda_contrato_id_fkey';
            columns: ['contrato_id'];
            isOneToOne: false;
            referencedRelation: 'contratos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'pedidos_venda_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'pedidos_venda_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      pedidos_venda_itens: {
        Row: {
          created_at: string | null;
          desconto: number;
          descricao: string | null;
          id: string;
          pedido_id: string;
          preco_unitario: number;
          produto_id: string | null;
          quantidade: number;
          tenant_id: string;
          total: number;
          unidade: string | null;
        };
        ComputedFields: never;
        Insert: {
          created_at?: string | null;
          desconto?: number;
          descricao?: string | null;
          id?: string;
          pedido_id: string;
          preco_unitario?: number;
          produto_id?: string | null;
          quantidade: number;
          tenant_id: string;
          total?: number;
          unidade?: string | null;
        };
        Update: {
          created_at?: string | null;
          desconto?: number;
          descricao?: string | null;
          id?: string;
          pedido_id?: string;
          preco_unitario?: number;
          produto_id?: string | null;
          quantidade?: number;
          tenant_id?: string;
          total?: number;
          unidade?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'pedidos_venda_itens_pedido_id_fkey';
            columns: ['pedido_id'];
            isOneToOne: false;
            referencedRelation: 'pedidos_venda';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'pedidos_venda_itens_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'produtos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'pedidos_venda_itens_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_abc_curve';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'pedidos_venda_itens_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_rupture_risk';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'pedidos_venda_itens_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_turnover';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'pedidos_venda_itens_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_valuation_summary';
            referencedColumns: ['produto_id'];
          },
        ];
      };
      perfis_usuario: {
        Row: {
          created_at: string | null;
          descricao: string | null;
          id: string;
          nome: string;
          permissoes: Json | null;
          tenant_id: string | null;
        };
        ComputedFields: never;
        Insert: {
          created_at?: string | null;
          descricao?: string | null;
          id?: string;
          nome: string;
          permissoes?: Json | null;
          tenant_id?: string | null;
        };
        Update: {
          created_at?: string | null;
          descricao?: string | null;
          id?: string;
          nome?: string;
          permissoes?: Json | null;
          tenant_id?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'perfis_usuario_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      periodos_contabeis: {
        Row: {
          ano: number;
          created_at: string | null;
          data_bloqueio_automatico: string | null;
          fazenda_id: string | null;
          fechado_em: string | null;
          fechado_por: string | null;
          id: string;
          mes: number;
          status: string;
          tenant_id: string;
          updated_at: string | null;
        };
        ComputedFields: never;
        Insert: {
          ano: number;
          created_at?: string | null;
          data_bloqueio_automatico?: string | null;
          fazenda_id?: string | null;
          fechado_em?: string | null;
          fechado_por?: string | null;
          id?: string;
          mes: number;
          status: string;
          tenant_id: string;
          updated_at?: string | null;
        };
        Update: {
          ano?: number;
          created_at?: string | null;
          data_bloqueio_automatico?: string | null;
          fazenda_id?: string | null;
          fechado_em?: string | null;
          fechado_por?: string | null;
          id?: string;
          mes?: number;
          status?: string;
          tenant_id?: string;
          updated_at?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'periodos_contabeis_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'periodos_contabeis_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      pesagens: {
        Row: {
          animal_id: string | null;
          aptidao_id: string | null;
          created_at: string | null;
          custo: number | null;
          data_pesagem: string;
          deleted_at: string | null;
          ecc: number | null;
          especie_id: string | null;
          fazenda_id: string | null;
          id: string;
          observacao: string | null;
          peso: number;
          tenant_id: string | null;
        };
        ComputedFields: never;
        Insert: {
          animal_id?: string | null;
          aptidao_id?: string | null;
          created_at?: string | null;
          custo?: number | null;
          data_pesagem?: string;
          deleted_at?: string | null;
          ecc?: number | null;
          especie_id?: string | null;
          fazenda_id?: string | null;
          id?: string;
          observacao?: string | null;
          peso: number;
          tenant_id?: string | null;
        };
        Update: {
          animal_id?: string | null;
          aptidao_id?: string | null;
          created_at?: string | null;
          custo?: number | null;
          data_pesagem?: string;
          deleted_at?: string | null;
          ecc?: number | null;
          especie_id?: string | null;
          fazenda_id?: string | null;
          id?: string;
          observacao?: string | null;
          peso?: number;
          tenant_id?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'pesagens_animal_id_fkey';
            columns: ['animal_id'];
            isOneToOne: false;
            referencedRelation: 'animais';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'pesagens_animal_id_fkey';
            columns: ['animal_id'];
            isOneToOne: false;
            referencedRelation: 'vw_animais_metricas_dashboard';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'pesagens_animal_id_fkey';
            columns: ['animal_id'];
            isOneToOne: false;
            referencedRelation: 'vw_custeio_cabeca_diario';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'pesagens_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'pesagens_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      produto_embalagens: {
        Row: {
          created_at: string | null;
          descricao: string;
          fator: number;
          fazenda_id: string | null;
          id: string;
          produto_id: string;
          tenant_id: string | null;
        };
        ComputedFields: never;
        Insert: {
          created_at?: string | null;
          descricao: string;
          fator: number;
          fazenda_id?: string | null;
          id?: string;
          produto_id: string;
          tenant_id?: string | null;
        };
        Update: {
          created_at?: string | null;
          descricao?: string;
          fator?: number;
          fazenda_id?: string | null;
          id?: string;
          produto_id?: string;
          tenant_id?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'produto_embalagens_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'produto_embalagens_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'produtos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'produto_embalagens_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_abc_curve';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'produto_embalagens_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_rupture_risk';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'produto_embalagens_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_turnover';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'produto_embalagens_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_valuation_summary';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'produto_embalagens_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      produto_fornecedor_de_para: {
        Row: {
          created_at: string;
          id: string;
          internal_product_id: string;
          match_count: number;
          supplier_id: string | null;
          supplier_product_code: string | null;
          supplier_product_name: string;
          tenant_id: string;
          updated_at: string;
        };
        ComputedFields: never;
        Insert: {
          created_at?: string;
          id?: string;
          internal_product_id: string;
          match_count?: number;
          supplier_id?: string | null;
          supplier_product_code?: string | null;
          supplier_product_name: string;
          tenant_id: string;
          updated_at?: string;
        };
        Update: {
          created_at?: string;
          id?: string;
          internal_product_id?: string;
          match_count?: number;
          supplier_id?: string | null;
          supplier_product_code?: string | null;
          supplier_product_name?: string;
          tenant_id?: string;
          updated_at?: string;
        };
        Relationships: [
          {
            foreignKeyName: 'produto_fornecedor_de_para_internal_product_id_fkey';
            columns: ['internal_product_id'];
            isOneToOne: false;
            referencedRelation: 'produtos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'produto_fornecedor_de_para_internal_product_id_fkey';
            columns: ['internal_product_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_abc_curve';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'produto_fornecedor_de_para_internal_product_id_fkey';
            columns: ['internal_product_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_rupture_risk';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'produto_fornecedor_de_para_internal_product_id_fkey';
            columns: ['internal_product_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_turnover';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'produto_fornecedor_de_para_internal_product_id_fkey';
            columns: ['internal_product_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_valuation_summary';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'produto_fornecedor_de_para_supplier_id_fkey';
            columns: ['supplier_id'];
            isOneToOne: false;
            referencedRelation: 'parceiros';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'produto_fornecedor_de_para_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      produtos: {
        Row: {
          c_class_trib: string | null;
          carencia_abate_dias: number | null;
          carencia_dias: number | null;
          carencia_leite_dias: number | null;
          categoria_id: string | null;
          cest: string | null;
          cnae_associado: string | null;
          codigo_servico_lc116: string | null;
          codigo_tributacao_nacional: string | null;
          controla_lote: boolean | null;
          created_at: string | null;
          cst_ibs_cbs: string | null;
          cst_icms: string | null;
          custo_medio: number | null;
          custo_padrao: number | null;
          custo_ultima_compra: number | null;
          deleted_at: string | null;
          descricao: string | null;
          ean: string | null;
          estoque_atual: number | null;
          estoque_minimo: number | null;
          fazenda_id: string | null;
          id: string;
          is_active: boolean | null;
          is_nutrition_feed: boolean | null;
          is_purchasable: boolean | null;
          is_sellable: boolean | null;
          is_storable: boolean | null;
          localizacao: string | null;
          marca: string | null;
          ncm: string | null;
          nome: string;
          origem_mercadoria: string | null;
          peso_unitario_kg: number | null;
          preco_custo: number | null;
          reforma_enquadramento: string | null;
          subcategoria_id: string | null;
          tenant_id: string | null;
          tipo: string | null;
          unidade: string | null;
          unidade_medida: string | null;
        };
        ComputedFields: never;
        Insert: {
          c_class_trib?: string | null;
          carencia_abate_dias?: number | null;
          carencia_dias?: number | null;
          carencia_leite_dias?: number | null;
          categoria_id?: string | null;
          cest?: string | null;
          cnae_associado?: string | null;
          codigo_servico_lc116?: string | null;
          codigo_tributacao_nacional?: string | null;
          controla_lote?: boolean | null;
          created_at?: string | null;
          cst_ibs_cbs?: string | null;
          cst_icms?: string | null;
          custo_medio?: number | null;
          custo_padrao?: number | null;
          custo_ultima_compra?: number | null;
          deleted_at?: string | null;
          descricao?: string | null;
          ean?: string | null;
          estoque_atual?: number | null;
          estoque_minimo?: number | null;
          fazenda_id?: string | null;
          id?: string;
          is_active?: boolean | null;
          is_nutrition_feed?: boolean | null;
          is_purchasable?: boolean | null;
          is_sellable?: boolean | null;
          is_storable?: boolean | null;
          localizacao?: string | null;
          marca?: string | null;
          ncm?: string | null;
          nome: string;
          origem_mercadoria?: string | null;
          peso_unitario_kg?: number | null;
          preco_custo?: number | null;
          reforma_enquadramento?: string | null;
          subcategoria_id?: string | null;
          tenant_id?: string | null;
          tipo?: string | null;
          unidade?: string | null;
          unidade_medida?: string | null;
        };
        Update: {
          c_class_trib?: string | null;
          carencia_abate_dias?: number | null;
          carencia_dias?: number | null;
          carencia_leite_dias?: number | null;
          categoria_id?: string | null;
          cest?: string | null;
          cnae_associado?: string | null;
          codigo_servico_lc116?: string | null;
          codigo_tributacao_nacional?: string | null;
          controla_lote?: boolean | null;
          created_at?: string | null;
          cst_ibs_cbs?: string | null;
          cst_icms?: string | null;
          custo_medio?: number | null;
          custo_padrao?: number | null;
          custo_ultima_compra?: number | null;
          deleted_at?: string | null;
          descricao?: string | null;
          ean?: string | null;
          estoque_atual?: number | null;
          estoque_minimo?: number | null;
          fazenda_id?: string | null;
          id?: string;
          is_active?: boolean | null;
          is_nutrition_feed?: boolean | null;
          is_purchasable?: boolean | null;
          is_sellable?: boolean | null;
          is_storable?: boolean | null;
          localizacao?: string | null;
          marca?: string | null;
          ncm?: string | null;
          nome?: string;
          origem_mercadoria?: string | null;
          peso_unitario_kg?: number | null;
          preco_custo?: number | null;
          reforma_enquadramento?: string | null;
          subcategoria_id?: string | null;
          tenant_id?: string | null;
          tipo?: string | null;
          unidade?: string | null;
          unidade_medida?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'produtos_categoria_id_fkey';
            columns: ['categoria_id'];
            isOneToOne: false;
            referencedRelation: 'categorias_sistema';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'produtos_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'produtos_subcategoria_id_fkey';
            columns: ['subcategoria_id'];
            isOneToOne: false;
            referencedRelation: 'categorias_sistema';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'produtos_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      profiles: {
        Row: {
          avatar_url: string | null;
          cargo_id: string | null;
          created_at: string | null;
          email: string | null;
          fazendas_permitidas: string[] | null;
          full_name: string | null;
          id: string;
          perfil_id: string | null;
          role: string | null;
          settings: Json | null;
          tenant_id: string | null;
        };
        ComputedFields: never;
        Insert: {
          avatar_url?: string | null;
          cargo_id?: string | null;
          created_at?: string | null;
          email?: string | null;
          fazendas_permitidas?: string[] | null;
          full_name?: string | null;
          id: string;
          perfil_id?: string | null;
          role?: string | null;
          settings?: Json | null;
          tenant_id?: string | null;
        };
        Update: {
          avatar_url?: string | null;
          cargo_id?: string | null;
          created_at?: string | null;
          email?: string | null;
          fazendas_permitidas?: string[] | null;
          full_name?: string | null;
          id?: string;
          perfil_id?: string | null;
          role?: string | null;
          settings?: Json | null;
          tenant_id?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'profiles_cargo_id_fkey';
            columns: ['cargo_id'];
            isOneToOne: false;
            referencedRelation: 'cargos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'profiles_perfil_id_fkey';
            columns: ['perfil_id'];
            isOneToOne: false;
            referencedRelation: 'perfis_usuario';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'profiles_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      protocolo_animais: {
        Row: {
          animal_id: string;
          aptidao_id: string | null;
          data_diagnostico: string | null;
          especie_id: string | null;
          etapa_saida_id: string | null;
          fazenda_id: string | null;
          id: string;
          lote_id: string | null;
          motivo_saida: string | null;
          observacoes: string | null;
          protocolo_id: string;
          resultado_final: string | null;
          status: string;
        };
        ComputedFields: never;
        Insert: {
          animal_id: string;
          aptidao_id?: string | null;
          data_diagnostico?: string | null;
          especie_id?: string | null;
          etapa_saida_id?: string | null;
          fazenda_id?: string | null;
          id?: string;
          lote_id?: string | null;
          motivo_saida?: string | null;
          observacoes?: string | null;
          protocolo_id: string;
          resultado_final?: string | null;
          status?: string;
        };
        Update: {
          animal_id?: string;
          aptidao_id?: string | null;
          data_diagnostico?: string | null;
          especie_id?: string | null;
          etapa_saida_id?: string | null;
          fazenda_id?: string | null;
          id?: string;
          lote_id?: string | null;
          motivo_saida?: string | null;
          observacoes?: string | null;
          protocolo_id?: string;
          resultado_final?: string | null;
          status?: string;
        };
        Relationships: [
          {
            foreignKeyName: 'protocolo_animais_animal_id_fkey';
            columns: ['animal_id'];
            isOneToOne: false;
            referencedRelation: 'animais';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'protocolo_animais_animal_id_fkey';
            columns: ['animal_id'];
            isOneToOne: false;
            referencedRelation: 'vw_animais_metricas_dashboard';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'protocolo_animais_animal_id_fkey';
            columns: ['animal_id'];
            isOneToOne: false;
            referencedRelation: 'vw_custeio_cabeca_diario';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'protocolo_animais_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'protocolo_animais_lote_id_fkey';
            columns: ['lote_id'];
            isOneToOne: false;
            referencedRelation: 'lotes';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'protocolo_animais_lote_id_fkey';
            columns: ['lote_id'];
            isOneToOne: false;
            referencedRelation: 'vw_lotes_simulador';
            referencedColumns: ['lote_id'];
          },
          {
            foreignKeyName: 'protocolo_animais_protocolo_id_fkey';
            columns: ['protocolo_id'];
            isOneToOne: false;
            referencedRelation: 'protocolos_reprodutivos';
            referencedColumns: ['id'];
          },
        ];
      };
      protocolo_etapas: {
        Row: {
          data_prevista: string;
          data_realizada: string | null;
          dia_relativo: number;
          farmacos: NonNullable<Json>;
          id: string;
          instrucao: string | null;
          nome_etapa: string;
          notas: string | null;
          obrigatorio: boolean;
          ordem: number;
          protocolo_id: string;
          status: string;
          template_etapa_id: string | null;
          tipo_acao: string | null;
        };
        ComputedFields: never;
        Insert: {
          data_prevista: string;
          data_realizada?: string | null;
          dia_relativo?: number;
          farmacos?: NonNullable<Json>;
          id?: string;
          instrucao?: string | null;
          nome_etapa: string;
          notas?: string | null;
          obrigatorio?: boolean;
          ordem?: number;
          protocolo_id: string;
          status?: string;
          template_etapa_id?: string | null;
          tipo_acao?: string | null;
        };
        Update: {
          data_prevista?: string;
          data_realizada?: string | null;
          dia_relativo?: number;
          farmacos?: NonNullable<Json>;
          id?: string;
          instrucao?: string | null;
          nome_etapa?: string;
          notas?: string | null;
          obrigatorio?: boolean;
          ordem?: number;
          protocolo_id?: string;
          status?: string;
          template_etapa_id?: string | null;
          tipo_acao?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'protocolo_etapas_protocolo_id_fkey';
            columns: ['protocolo_id'];
            isOneToOne: false;
            referencedRelation: 'protocolos_reprodutivos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'protocolo_etapas_template_etapa_id_fkey';
            columns: ['template_etapa_id'];
            isOneToOne: false;
            referencedRelation: 'protocolo_template_etapas';
            referencedColumns: ['id'];
          },
        ];
      };
      protocolo_sanitario_etapas: {
        Row: {
          dia_relativo: number;
          dose: string | null;
          id: string;
          ordem: number;
          produto_id: string | null;
          produto_nome: string | null;
          template_id: string;
          via: string | null;
        };
        ComputedFields: never;
        Insert: {
          dia_relativo?: number;
          dose?: string | null;
          id?: string;
          ordem?: number;
          produto_id?: string | null;
          produto_nome?: string | null;
          template_id: string;
          via?: string | null;
        };
        Update: {
          dia_relativo?: number;
          dose?: string | null;
          id?: string;
          ordem?: number;
          produto_id?: string | null;
          produto_nome?: string | null;
          template_id?: string;
          via?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'protocolo_sanitario_etapas_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'produtos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'protocolo_sanitario_etapas_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_abc_curve';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'protocolo_sanitario_etapas_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_rupture_risk';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'protocolo_sanitario_etapas_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_turnover';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'protocolo_sanitario_etapas_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_valuation_summary';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'protocolo_sanitario_etapas_template_id_fkey';
            columns: ['template_id'];
            isOneToOne: false;
            referencedRelation: 'protocolo_sanitario_templates';
            referencedColumns: ['id'];
          },
        ];
      };
      protocolo_sanitario_templates: {
        Row: {
          categoria: string;
          created_at: string | null;
          descricao: string | null;
          fazenda_id: string | null;
          id: string;
          is_sistema: boolean;
          nome: string;
          status: string;
          tenant_id: string | null;
        };
        ComputedFields: never;
        Insert: {
          categoria?: string;
          created_at?: string | null;
          descricao?: string | null;
          fazenda_id?: string | null;
          id?: string;
          is_sistema?: boolean;
          nome: string;
          status?: string;
          tenant_id?: string | null;
        };
        Update: {
          categoria?: string;
          created_at?: string | null;
          descricao?: string | null;
          fazenda_id?: string | null;
          id?: string;
          is_sistema?: boolean;
          nome?: string;
          status?: string;
          tenant_id?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'protocolo_sanitario_templates_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'protocolo_sanitario_templates_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      protocolo_template_etapas: {
        Row: {
          dia_relativo: number;
          id: string;
          instrucao: string | null;
          nome_etapa: string;
          obrigatorio: boolean;
          ordem: number;
          template_id: string;
          tipo_acao: string;
        };
        ComputedFields: never;
        Insert: {
          dia_relativo?: number;
          id?: string;
          instrucao?: string | null;
          nome_etapa: string;
          obrigatorio?: boolean;
          ordem?: number;
          template_id: string;
          tipo_acao?: string;
        };
        Update: {
          dia_relativo?: number;
          id?: string;
          instrucao?: string | null;
          nome_etapa?: string;
          obrigatorio?: boolean;
          ordem?: number;
          template_id?: string;
          tipo_acao?: string;
        };
        Relationships: [
          {
            foreignKeyName: 'protocolo_template_etapas_template_id_fkey';
            columns: ['template_id'];
            isOneToOne: false;
            referencedRelation: 'protocolo_templates';
            referencedColumns: ['id'];
          },
        ];
      };
      protocolo_templates: {
        Row: {
          created_at: string | null;
          descricao: string | null;
          id: string;
          is_sistema: boolean;
          nome: string;
          tenant_id: string | null;
          tipo: string;
        };
        ComputedFields: never;
        Insert: {
          created_at?: string | null;
          descricao?: string | null;
          id?: string;
          is_sistema?: boolean;
          nome: string;
          tenant_id?: string | null;
          tipo?: string;
        };
        Update: {
          created_at?: string | null;
          descricao?: string | null;
          id?: string;
          is_sistema?: boolean;
          nome?: string;
          tenant_id?: string | null;
          tipo?: string;
        };
        Relationships: [
          {
            foreignKeyName: 'protocolo_templates_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      protocolos: {
        Row: {
          categoria: string;
          created_at: string | null;
          fazenda_id: string | null;
          id: string;
          nome: string;
          passos: NonNullable<Json>;
          status: string | null;
          tenant_id: string | null;
        };
        ComputedFields: never;
        Insert: {
          categoria: string;
          created_at?: string | null;
          fazenda_id?: string | null;
          id?: string;
          nome: string;
          passos?: NonNullable<Json>;
          status?: string | null;
          tenant_id?: string | null;
        };
        Update: {
          categoria?: string;
          created_at?: string | null;
          fazenda_id?: string | null;
          id?: string;
          nome?: string;
          passos?: NonNullable<Json>;
          status?: string | null;
          tenant_id?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'protocolos_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
        ];
      };
      protocolos_reprodutivos: {
        Row: {
          cancelado_em: string | null;
          created_at: string | null;
          data_conclusao: string | null;
          data_fim_monta: string | null;
          data_inicio: string;
          fazenda_id: string | null;
          id: string;
          motivo_cancelamento: string | null;
          nome: string;
          observacoes: string | null;
          status: string;
          tecnico_resp: string | null;
          template_id: string | null;
          tenant_id: string;
          tipo: string;
          touro_id: string | null;
        };
        ComputedFields: never;
        Insert: {
          cancelado_em?: string | null;
          created_at?: string | null;
          data_conclusao?: string | null;
          data_fim_monta?: string | null;
          data_inicio?: string;
          fazenda_id?: string | null;
          id?: string;
          motivo_cancelamento?: string | null;
          nome: string;
          observacoes?: string | null;
          status?: string;
          tecnico_resp?: string | null;
          template_id?: string | null;
          tenant_id: string;
          tipo?: string;
          touro_id?: string | null;
        };
        Update: {
          cancelado_em?: string | null;
          created_at?: string | null;
          data_conclusao?: string | null;
          data_fim_monta?: string | null;
          data_inicio?: string;
          fazenda_id?: string | null;
          id?: string;
          motivo_cancelamento?: string | null;
          nome?: string;
          observacoes?: string | null;
          status?: string;
          tecnico_resp?: string | null;
          template_id?: string | null;
          tenant_id?: string;
          tipo?: string;
          touro_id?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'protocolos_reprodutivos_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'protocolos_reprodutivos_template_id_fkey';
            columns: ['template_id'];
            isOneToOne: false;
            referencedRelation: 'protocolo_templates';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'protocolos_reprodutivos_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      push_subscriptions: {
        Row: {
          auth: string;
          created_at: string;
          endpoint: string;
          id: string;
          p256dh: string;
          tenant_id: string;
          user_agent: string | null;
          user_id: string;
        };
        ComputedFields: never;
        Insert: {
          auth: string;
          created_at?: string;
          endpoint: string;
          id?: string;
          p256dh: string;
          tenant_id: string;
          user_agent?: string | null;
          user_id?: string;
        };
        Update: {
          auth?: string;
          created_at?: string;
          endpoint?: string;
          id?: string;
          p256dh?: string;
          tenant_id?: string;
          user_agent?: string | null;
          user_id?: string;
        };
        Relationships: [
          {
            foreignKeyName: 'push_subscriptions_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      record_locks: {
        Row: {
          expires_at: string | null;
          id: string;
          locked_at: string | null;
          record_id: string | null;
          table_name: string | null;
          user_id: string | null;
          user_name: string | null;
        };
        ComputedFields: never;
        Insert: {
          expires_at?: string | null;
          id?: string;
          locked_at?: string | null;
          record_id?: string | null;
          table_name?: string | null;
          user_id?: string | null;
          user_name?: string | null;
        };
        Update: {
          expires_at?: string | null;
          id?: string;
          locked_at?: string | null;
          record_id?: string | null;
          table_name?: string | null;
          user_id?: string | null;
          user_name?: string | null;
        };
        Relationships: [];
      };
      reforma_etapas: {
        Row: {
          created_at: string | null;
          created_by: string | null;
          custo_etapa: number | null;
          custo_hora: number | null;
          data_registro: string;
          horas_trabalhadas: number | null;
          id: string;
          itens_consumidos: Json | null;
          maquina_id: string | null;
          observacoes: string | null;
          reforma_id: string;
          tenant_id: string;
          tipo_etapa: string;
        };
        ComputedFields: never;
        Insert: {
          created_at?: string | null;
          created_by?: string | null;
          custo_etapa?: number | null;
          custo_hora?: number | null;
          data_registro: string;
          horas_trabalhadas?: number | null;
          id?: string;
          itens_consumidos?: Json | null;
          maquina_id?: string | null;
          observacoes?: string | null;
          reforma_id: string;
          tenant_id: string;
          tipo_etapa: string;
        };
        Update: {
          created_at?: string | null;
          created_by?: string | null;
          custo_etapa?: number | null;
          custo_hora?: number | null;
          data_registro?: string;
          horas_trabalhadas?: number | null;
          id?: string;
          itens_consumidos?: Json | null;
          maquina_id?: string | null;
          observacoes?: string | null;
          reforma_id?: string;
          tenant_id?: string;
          tipo_etapa?: string;
        };
        Relationships: [
          {
            foreignKeyName: 'reforma_etapas_maquina_id_fkey';
            columns: ['maquina_id'];
            isOneToOne: false;
            referencedRelation: 'maquinas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'reforma_etapas_maquina_id_fkey';
            columns: ['maquina_id'];
            isOneToOne: false;
            referencedRelation: 'vw_frota_custo_maquina';
            referencedColumns: ['maquina_id'];
          },
          {
            foreignKeyName: 'reforma_etapas_reforma_id_fkey';
            columns: ['reforma_id'];
            isOneToOne: false;
            referencedRelation: 'reformas_pasto';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'reforma_etapas_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      reforma_parametros: {
        Row: {
          ano: number;
          created_at: string;
          id: string;
          observacao: string | null;
          pct_credito_presumido: number | null;
          regime_tributario: string;
          tenant_id: string;
          updated_at: string;
        };
        ComputedFields: never;
        Insert: {
          ano: number;
          created_at?: string;
          id?: string;
          observacao?: string | null;
          pct_credito_presumido?: number | null;
          regime_tributario: string;
          tenant_id: string;
          updated_at?: string;
        };
        Update: {
          ano?: number;
          created_at?: string;
          id?: string;
          observacao?: string | null;
          pct_credito_presumido?: number | null;
          regime_tributario?: string;
          tenant_id?: string;
          updated_at?: string;
        };
        Relationships: [];
      };
      reformas_pasto: {
        Row: {
          analise_ca_cmolc: number | null;
          analise_p_mgdm3: number | null;
          analise_v_percent: number | null;
          created_at: string | null;
          created_by: string | null;
          custo_insumos: number | null;
          custo_maquinario: number | null;
          custo_total: number | null;
          data_fim: string | null;
          data_inicio: string;
          fazenda_id: string;
          foto_antes_url: string | null;
          foto_depois_url: string | null;
          id: string;
          objetivo: string | null;
          observacoes: string | null;
          pasto_id: string;
          status: string | null;
          tenant_id: string;
          updated_at: string | null;
        };
        ComputedFields: never;
        Insert: {
          analise_ca_cmolc?: number | null;
          analise_p_mgdm3?: number | null;
          analise_v_percent?: number | null;
          created_at?: string | null;
          created_by?: string | null;
          custo_insumos?: number | null;
          custo_maquinario?: number | null;
          custo_total?: number | null;
          data_fim?: string | null;
          data_inicio: string;
          fazenda_id: string;
          foto_antes_url?: string | null;
          foto_depois_url?: string | null;
          id?: string;
          objetivo?: string | null;
          observacoes?: string | null;
          pasto_id: string;
          status?: string | null;
          tenant_id: string;
          updated_at?: string | null;
        };
        Update: {
          analise_ca_cmolc?: number | null;
          analise_p_mgdm3?: number | null;
          analise_v_percent?: number | null;
          created_at?: string | null;
          created_by?: string | null;
          custo_insumos?: number | null;
          custo_maquinario?: number | null;
          custo_total?: number | null;
          data_fim?: string | null;
          data_inicio?: string;
          fazenda_id?: string;
          foto_antes_url?: string | null;
          foto_depois_url?: string | null;
          id?: string;
          objetivo?: string | null;
          observacoes?: string | null;
          pasto_id?: string;
          status?: string | null;
          tenant_id?: string;
          updated_at?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'reformas_pasto_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'reformas_pasto_pasto_id_fkey';
            columns: ['pasto_id'];
            isOneToOne: false;
            referencedRelation: 'pastos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'reformas_pasto_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      romaneio_historico: {
        Row: {
          created_at: string | null;
          id: string;
          observacao: string | null;
          romaneio_id: string;
          status_anterior: string | null;
          status_novo: string;
          tenant_id: string;
          usuario_id: string | null;
        };
        ComputedFields: never;
        Insert: {
          created_at?: string | null;
          id?: string;
          observacao?: string | null;
          romaneio_id: string;
          status_anterior?: string | null;
          status_novo: string;
          tenant_id: string;
          usuario_id?: string | null;
        };
        Update: {
          created_at?: string | null;
          id?: string;
          observacao?: string | null;
          romaneio_id?: string;
          status_anterior?: string | null;
          status_novo?: string;
          tenant_id?: string;
          usuario_id?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'romaneio_historico_romaneio_id_fkey';
            columns: ['romaneio_id'];
            isOneToOne: false;
            referencedRelation: 'romaneios';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'romaneio_historico_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      romaneios: {
        Row: {
          acerto_base: string | null;
          acerto_data: string | null;
          acerto_em: string | null;
          acerto_observacao: string | null;
          acerto_por: string | null;
          acerto_vencimento: string | null;
          animais_qtd: number;
          aptidao_id: string | null;
          codigo: string;
          composicao_carga: Json | null;
          comprador: string;
          comprador_cnpj: string | null;
          created_at: string | null;
          created_by: string | null;
          data: string;
          data_chegada: string | null;
          destino: string;
          especie_id: string | null;
          fazenda_destino_id: string | null;
          fazenda_id: string;
          funrural_pct: number | null;
          gta_numero: string | null;
          gta_serie: string | null;
          id: string;
          mortos_qtd: number;
          motivo_cancelamento: string | null;
          motorista: string | null;
          motorista_cpf: string | null;
          nfe: string | null;
          observacao_chegada: string | null;
          observacoes: string | null;
          peso_carcaca_kg: number | null;
          peso_chegada_kg: number | null;
          peso_vivo_acerto_kg: number | null;
          placa: string | null;
          preco_acerto: number | null;
          preco_por_arroba: number | null;
          rendimento_real_pct: number | null;
          status: string;
          tenant_id: string;
          tipo_destino: string | null;
          tipo_veiculo: string | null;
          updated_at: string | null;
          valor_bonificacoes: number | null;
          valor_bruto: number | null;
          valor_descontos: number | null;
          valor_estimado: number;
          valor_funrural: number | null;
          valor_liquido: number | null;
        };
        ComputedFields: never;
        Insert: {
          acerto_base?: string | null;
          acerto_data?: string | null;
          acerto_em?: string | null;
          acerto_observacao?: string | null;
          acerto_por?: string | null;
          acerto_vencimento?: string | null;
          animais_qtd?: number;
          aptidao_id?: string | null;
          codigo: string;
          composicao_carga?: Json | null;
          comprador: string;
          comprador_cnpj?: string | null;
          created_at?: string | null;
          created_by?: string | null;
          data?: string;
          data_chegada?: string | null;
          destino: string;
          especie_id?: string | null;
          fazenda_destino_id?: string | null;
          fazenda_id: string;
          funrural_pct?: number | null;
          gta_numero?: string | null;
          gta_serie?: string | null;
          id?: string;
          mortos_qtd?: number;
          motivo_cancelamento?: string | null;
          motorista?: string | null;
          motorista_cpf?: string | null;
          nfe?: string | null;
          observacao_chegada?: string | null;
          observacoes?: string | null;
          peso_carcaca_kg?: number | null;
          peso_chegada_kg?: number | null;
          peso_vivo_acerto_kg?: number | null;
          placa?: string | null;
          preco_acerto?: number | null;
          preco_por_arroba?: number | null;
          rendimento_real_pct?: number | null;
          status?: string;
          tenant_id: string;
          tipo_destino?: string | null;
          tipo_veiculo?: string | null;
          updated_at?: string | null;
          valor_bonificacoes?: number | null;
          valor_bruto?: number | null;
          valor_descontos?: number | null;
          valor_estimado?: number;
          valor_funrural?: number | null;
          valor_liquido?: number | null;
        };
        Update: {
          acerto_base?: string | null;
          acerto_data?: string | null;
          acerto_em?: string | null;
          acerto_observacao?: string | null;
          acerto_por?: string | null;
          acerto_vencimento?: string | null;
          animais_qtd?: number;
          aptidao_id?: string | null;
          codigo?: string;
          composicao_carga?: Json | null;
          comprador?: string;
          comprador_cnpj?: string | null;
          created_at?: string | null;
          created_by?: string | null;
          data?: string;
          data_chegada?: string | null;
          destino?: string;
          especie_id?: string | null;
          fazenda_destino_id?: string | null;
          fazenda_id?: string;
          funrural_pct?: number | null;
          gta_numero?: string | null;
          gta_serie?: string | null;
          id?: string;
          mortos_qtd?: number;
          motivo_cancelamento?: string | null;
          motorista?: string | null;
          motorista_cpf?: string | null;
          nfe?: string | null;
          observacao_chegada?: string | null;
          observacoes?: string | null;
          peso_carcaca_kg?: number | null;
          peso_chegada_kg?: number | null;
          peso_vivo_acerto_kg?: number | null;
          placa?: string | null;
          preco_acerto?: number | null;
          preco_por_arroba?: number | null;
          rendimento_real_pct?: number | null;
          status?: string;
          tenant_id?: string;
          tipo_destino?: string | null;
          tipo_veiculo?: string | null;
          updated_at?: string | null;
          valor_bonificacoes?: number | null;
          valor_bruto?: number | null;
          valor_descontos?: number | null;
          valor_estimado?: number;
          valor_funrural?: number | null;
          valor_liquido?: number | null;
        };
        Relationships: [
          {
            foreignKeyName: 'romaneios_fazenda_destino_id_fkey';
            columns: ['fazenda_destino_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'romaneios_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'romaneios_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      romaneios_animais: {
        Row: {
          animal_id: string;
          created_at: string;
          id: string;
          peso_embarque: number | null;
          romaneio_id: string;
          tenant_id: string;
        };
        ComputedFields: never;
        Insert: {
          animal_id: string;
          created_at?: string;
          id?: string;
          peso_embarque?: number | null;
          romaneio_id: string;
          tenant_id: string;
        };
        Update: {
          animal_id?: string;
          created_at?: string;
          id?: string;
          peso_embarque?: number | null;
          romaneio_id?: string;
          tenant_id?: string;
        };
        Relationships: [
          {
            foreignKeyName: 'romaneios_animais_animal_id_fkey';
            columns: ['animal_id'];
            isOneToOne: false;
            referencedRelation: 'animais';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'romaneios_animais_animal_id_fkey';
            columns: ['animal_id'];
            isOneToOne: false;
            referencedRelation: 'vw_animais_metricas_dashboard';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'romaneios_animais_animal_id_fkey';
            columns: ['animal_id'];
            isOneToOne: false;
            referencedRelation: 'vw_custeio_cabeca_diario';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'romaneios_animais_romaneio_id_fkey';
            columns: ['romaneio_id'];
            isOneToOne: false;
            referencedRelation: 'romaneios';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'romaneios_animais_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      saas_addons: {
        Row: {
          billing_cycle: string;
          created_at: string | null;
          description: string | null;
          id: string;
          is_active: boolean | null;
          metadata: Json | null;
          name: string;
          price: number;
          type: string;
          updated_at: string | null;
        };
        ComputedFields: never;
        Insert: {
          billing_cycle?: string;
          created_at?: string | null;
          description?: string | null;
          id?: string;
          is_active?: boolean | null;
          metadata?: Json | null;
          name: string;
          price?: number;
          type: string;
          updated_at?: string | null;
        };
        Update: {
          billing_cycle?: string;
          created_at?: string | null;
          description?: string | null;
          id?: string;
          is_active?: boolean | null;
          metadata?: Json | null;
          name?: string;
          price?: number;
          type?: string;
          updated_at?: string | null;
        };
        Relationships: [];
      };
      saas_audit_logs: {
        Row: {
          action_type: string;
          admin_id: string | null;
          created_at: string | null;
          details: Json | null;
          id: string;
          target_tenant_id: string | null;
        };
        ComputedFields: never;
        Insert: {
          action_type: string;
          admin_id?: string | null;
          created_at?: string | null;
          details?: Json | null;
          id?: string;
          target_tenant_id?: string | null;
        };
        Update: {
          action_type?: string;
          admin_id?: string | null;
          created_at?: string | null;
          details?: Json | null;
          id?: string;
          target_tenant_id?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'saas_audit_logs_target_tenant_id_fkey';
            columns: ['target_tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      saas_campaigns: {
        Row: {
          created_at: string;
          discount_percentage: number;
          end_date: string;
          id: string;
          is_active: boolean | null;
          name: string;
          start_date: string;
          target_plan_ids: string[] | null;
        };
        ComputedFields: never;
        Insert: {
          created_at?: string;
          discount_percentage: number;
          end_date: string;
          id?: string;
          is_active?: boolean | null;
          name: string;
          start_date: string;
          target_plan_ids?: string[] | null;
        };
        Update: {
          created_at?: string;
          discount_percentage?: number;
          end_date?: string;
          id?: string;
          is_active?: boolean | null;
          name?: string;
          start_date?: string;
          target_plan_ids?: string[] | null;
        };
        Relationships: [];
      };
      saas_gateway_settings: {
        Row: {
          api_key: string | null;
          encryption_key: string | null;
          environment: string | null;
          gateway_name: string;
          id: string;
          is_active: boolean | null;
          secret_key: string | null;
          updated_at: string | null;
          updated_by: string | null;
        };
        ComputedFields: never;
        Insert: {
          api_key?: string | null;
          encryption_key?: string | null;
          environment?: string | null;
          gateway_name: string;
          id?: string;
          is_active?: boolean | null;
          secret_key?: string | null;
          updated_at?: string | null;
          updated_by?: string | null;
        };
        Update: {
          api_key?: string | null;
          encryption_key?: string | null;
          environment?: string | null;
          gateway_name?: string;
          id?: string;
          is_active?: boolean | null;
          secret_key?: string | null;
          updated_at?: string | null;
          updated_by?: string | null;
        };
        Relationships: [];
      };
      saas_invoices: {
        Row: {
          amount: number;
          boleto_url: string | null;
          created_at: string | null;
          due_date: string;
          gateway: string | null;
          gateway_payment_ids: Json | null;
          id: string;
          invoice_number: number | null;
          invoice_pdf: string | null;
          notes: string | null;
          paid_at: string | null;
          payment_link: string | null;
          plan_name: string;
          receipt_url: string | null;
          status: string;
          tenant_id: string | null;
        };
        ComputedFields: never;
        Insert: {
          amount: number;
          boleto_url?: string | null;
          created_at?: string | null;
          due_date: string;
          gateway?: string | null;
          gateway_payment_ids?: Json | null;
          id?: string;
          invoice_number?: number | null;
          invoice_pdf?: string | null;
          notes?: string | null;
          paid_at?: string | null;
          payment_link?: string | null;
          plan_name: string;
          receipt_url?: string | null;
          status: string;
          tenant_id?: string | null;
        };
        Update: {
          amount?: number;
          boleto_url?: string | null;
          created_at?: string | null;
          due_date?: string;
          gateway?: string | null;
          gateway_payment_ids?: Json | null;
          id?: string;
          invoice_number?: number | null;
          invoice_pdf?: string | null;
          notes?: string | null;
          paid_at?: string | null;
          payment_link?: string | null;
          plan_name?: string;
          receipt_url?: string | null;
          status?: string;
          tenant_id?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'saas_invoices_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      saas_leads: {
        Row: {
          company_name: string | null;
          created_at: string | null;
          email: string;
          id: string;
          name: string;
          notes: string | null;
          phone: string | null;
          status: string | null;
        };
        ComputedFields: never;
        Insert: {
          company_name?: string | null;
          created_at?: string | null;
          email: string;
          id?: string;
          name: string;
          notes?: string | null;
          phone?: string | null;
          status?: string | null;
        };
        Update: {
          company_name?: string | null;
          created_at?: string | null;
          email?: string;
          id?: string;
          name?: string;
          notes?: string | null;
          phone?: string | null;
          status?: string | null;
        };
        Relationships: [];
      };
      saas_payment_settings: {
        Row: {
          default_boleto_gateway: string;
          default_card_gateway: string;
          default_pix_gateway: string;
          id: string;
          updated_at: string | null;
        };
        ComputedFields: never;
        Insert: {
          default_boleto_gateway?: string;
          default_card_gateway?: string;
          default_pix_gateway?: string;
          id?: string;
          updated_at?: string | null;
        };
        Update: {
          default_boleto_gateway?: string;
          default_card_gateway?: string;
          default_pix_gateway?: string;
          id?: string;
          updated_at?: string | null;
        };
        Relationships: [];
      };
      saas_plans: {
        Row: {
          animals_limit: number | null;
          asaas_plan_id: string | null;
          billing_cycle: string | null;
          companies_limit: number | null;
          created_at: string | null;
          farms_limit: number | null;
          features: string[] | null;
          id: string;
          is_public: boolean | null;
          modules: Json | null;
          name: string;
          pagarme_plan_id: string | null;
          price: number;
          price_per_animal_extra: string | null;
          price_per_user_extra: string | null;
          settings: Json | null;
          storage_gb: number;
          stripe_plan_id: string | null;
          users_limit: number;
        };
        ComputedFields: never;
        Insert: {
          animals_limit?: number | null;
          asaas_plan_id?: string | null;
          billing_cycle?: string | null;
          companies_limit?: number | null;
          created_at?: string | null;
          farms_limit?: number | null;
          features?: string[] | null;
          id?: string;
          is_public?: boolean | null;
          modules?: Json | null;
          name: string;
          pagarme_plan_id?: string | null;
          price: number;
          price_per_animal_extra?: string | null;
          price_per_user_extra?: string | null;
          settings?: Json | null;
          storage_gb: number;
          stripe_plan_id?: string | null;
          users_limit: number;
        };
        Update: {
          animals_limit?: number | null;
          asaas_plan_id?: string | null;
          billing_cycle?: string | null;
          companies_limit?: number | null;
          created_at?: string | null;
          farms_limit?: number | null;
          features?: string[] | null;
          id?: string;
          is_public?: boolean | null;
          modules?: Json | null;
          name?: string;
          pagarme_plan_id?: string | null;
          price?: number;
          price_per_animal_extra?: string | null;
          price_per_user_extra?: string | null;
          settings?: Json | null;
          storage_gb?: number;
          stripe_plan_id?: string | null;
          users_limit?: number;
        };
        Relationships: [];
      };
      saas_tenant_addons: {
        Row: {
          addon_id: string;
          created_at: string | null;
          current_period_end: string | null;
          id: string;
          status: string;
          tenant_id: string;
          updated_at: string | null;
        };
        ComputedFields: never;
        Insert: {
          addon_id: string;
          created_at?: string | null;
          current_period_end?: string | null;
          id?: string;
          status?: string;
          tenant_id: string;
          updated_at?: string | null;
        };
        Update: {
          addon_id?: string;
          created_at?: string | null;
          current_period_end?: string | null;
          id?: string;
          status?: string;
          tenant_id?: string;
          updated_at?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'saas_tenant_addons_addon_id_fkey';
            columns: ['addon_id'];
            isOneToOne: false;
            referencedRelation: 'saas_addons';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'saas_tenant_addons_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      saldos_estoque: {
        Row: {
          created_at: string | null;
          custo_medio: number;
          data_validade: string | null;
          deposito_id: string;
          fazenda_id: string | null;
          id: string;
          lote: string | null;
          produto_id: string;
          quantidade: number;
          tenant_id: string;
          updated_at: string | null;
          valor_total: number;
        };
        ComputedFields: never;
        Insert: {
          created_at?: string | null;
          custo_medio?: number;
          data_validade?: string | null;
          deposito_id: string;
          fazenda_id?: string | null;
          id?: string;
          lote?: string | null;
          produto_id: string;
          quantidade?: number;
          tenant_id: string;
          updated_at?: string | null;
          valor_total?: number;
        };
        Update: {
          created_at?: string | null;
          custo_medio?: number;
          data_validade?: string | null;
          deposito_id?: string;
          fazenda_id?: string | null;
          id?: string;
          lote?: string | null;
          produto_id?: string;
          quantidade?: number;
          tenant_id?: string;
          updated_at?: string | null;
          valor_total?: number;
        };
        Relationships: [
          {
            foreignKeyName: 'saldos_estoque_deposito_id_fkey';
            columns: ['deposito_id'];
            isOneToOne: false;
            referencedRelation: 'depositos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'saldos_estoque_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'saldos_estoque_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'produtos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'saldos_estoque_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_abc_curve';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'saldos_estoque_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_rupture_risk';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'saldos_estoque_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_turnover';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'saldos_estoque_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_valuation_summary';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'saldos_estoque_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      saldos_por_lote: {
        Row: {
          created_at: string | null;
          deposito_id: string;
          fazenda_id: string | null;
          id: string;
          lote: string;
          produto_id: string;
          quantidade: number;
          tenant_id: string;
          updated_at: string | null;
          validade: string | null;
        };
        ComputedFields: never;
        Insert: {
          created_at?: string | null;
          deposito_id: string;
          fazenda_id?: string | null;
          id?: string;
          lote: string;
          produto_id: string;
          quantidade?: number;
          tenant_id: string;
          updated_at?: string | null;
          validade?: string | null;
        };
        Update: {
          created_at?: string | null;
          deposito_id?: string;
          fazenda_id?: string | null;
          id?: string;
          lote?: string;
          produto_id?: string;
          quantidade?: number;
          tenant_id?: string;
          updated_at?: string | null;
          validade?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'saldos_por_lote_deposito_id_fkey';
            columns: ['deposito_id'];
            isOneToOne: false;
            referencedRelation: 'depositos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'saldos_por_lote_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'produtos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'saldos_por_lote_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_abc_curve';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'saldos_por_lote_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_rupture_risk';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'saldos_por_lote_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_turnover';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'saldos_por_lote_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_valuation_summary';
            referencedColumns: ['produto_id'];
          },
        ];
      };
      sanidade: {
        Row: {
          animal_id: string | null;
          aplicador: string | null;
          aptidao_id: string | null;
          carencia_abate_dias: number | null;
          carencia_dias: number | null;
          carencia_leite_dias: number | null;
          created_at: string | null;
          custo: number | null;
          data_manejo: string;
          data_revisao: string | null;
          deleted_at: string | null;
          deposito_id: string | null;
          dose: string | null;
          especie_id: string | null;
          fazenda_id: string | null;
          id: string;
          local_aplicacao: string | null;
          lote_fabricante: string | null;
          lote_id: string | null;
          lote_produto: string | null;
          observacao: string | null;
          produto: string | null;
          produto_id: string | null;
          receituario: string | null;
          status: string | null;
          temperatura_aplicacao: string | null;
          tenant_id: string | null;
          tipo: string | null;
          titulo: string | null;
          updated_at: string | null;
          validade_produto: string | null;
          veterinario: string | null;
          via_aplicacao: string | null;
        };
        ComputedFields: never;
        Insert: {
          animal_id?: string | null;
          aplicador?: string | null;
          aptidao_id?: string | null;
          carencia_abate_dias?: number | null;
          carencia_dias?: number | null;
          carencia_leite_dias?: number | null;
          created_at?: string | null;
          custo?: number | null;
          data_manejo?: string;
          data_revisao?: string | null;
          deleted_at?: string | null;
          deposito_id?: string | null;
          dose?: string | null;
          especie_id?: string | null;
          fazenda_id?: string | null;
          id?: string;
          local_aplicacao?: string | null;
          lote_fabricante?: string | null;
          lote_id?: string | null;
          lote_produto?: string | null;
          observacao?: string | null;
          produto?: string | null;
          produto_id?: string | null;
          receituario?: string | null;
          status?: string | null;
          temperatura_aplicacao?: string | null;
          tenant_id?: string | null;
          tipo?: string | null;
          titulo?: string | null;
          updated_at?: string | null;
          validade_produto?: string | null;
          veterinario?: string | null;
          via_aplicacao?: string | null;
        };
        Update: {
          animal_id?: string | null;
          aplicador?: string | null;
          aptidao_id?: string | null;
          carencia_abate_dias?: number | null;
          carencia_dias?: number | null;
          carencia_leite_dias?: number | null;
          created_at?: string | null;
          custo?: number | null;
          data_manejo?: string;
          data_revisao?: string | null;
          deleted_at?: string | null;
          deposito_id?: string | null;
          dose?: string | null;
          especie_id?: string | null;
          fazenda_id?: string | null;
          id?: string;
          local_aplicacao?: string | null;
          lote_fabricante?: string | null;
          lote_id?: string | null;
          lote_produto?: string | null;
          observacao?: string | null;
          produto?: string | null;
          produto_id?: string | null;
          receituario?: string | null;
          status?: string | null;
          temperatura_aplicacao?: string | null;
          tenant_id?: string | null;
          tipo?: string | null;
          titulo?: string | null;
          updated_at?: string | null;
          validade_produto?: string | null;
          veterinario?: string | null;
          via_aplicacao?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'sanidade_animal_id_fkey';
            columns: ['animal_id'];
            isOneToOne: false;
            referencedRelation: 'animais';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'sanidade_animal_id_fkey';
            columns: ['animal_id'];
            isOneToOne: false;
            referencedRelation: 'vw_animais_metricas_dashboard';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'sanidade_animal_id_fkey';
            columns: ['animal_id'];
            isOneToOne: false;
            referencedRelation: 'vw_custeio_cabeca_diario';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'sanidade_deposito_id_fkey';
            columns: ['deposito_id'];
            isOneToOne: false;
            referencedRelation: 'depositos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'sanidade_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'sanidade_lote_id_fkey';
            columns: ['lote_id'];
            isOneToOne: false;
            referencedRelation: 'lotes';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'sanidade_lote_id_fkey';
            columns: ['lote_id'];
            isOneToOne: false;
            referencedRelation: 'vw_lotes_simulador';
            referencedColumns: ['lote_id'];
          },
          {
            foreignKeyName: 'sanidade_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      sanidade_animais: {
        Row: {
          animal_id: string | null;
          aptidao_id: string | null;
          created_at: string | null;
          data_aplicacao: string | null;
          especie_id: string | null;
          fase: string | null;
          fazenda_id: string | null;
          id: string;
          produto_id: string | null;
          quantidade_dose: number | null;
          sanidade_id: string | null;
          tenant_id: string | null;
          valor_total_aplicado: number | null;
          valor_unitario_aplicado: number | null;
        };
        ComputedFields: never;
        Insert: {
          animal_id?: string | null;
          aptidao_id?: string | null;
          created_at?: string | null;
          data_aplicacao?: string | null;
          especie_id?: string | null;
          fase?: string | null;
          fazenda_id?: string | null;
          id?: string;
          produto_id?: string | null;
          quantidade_dose?: number | null;
          sanidade_id?: string | null;
          tenant_id?: string | null;
          valor_total_aplicado?: number | null;
          valor_unitario_aplicado?: number | null;
        };
        Update: {
          animal_id?: string | null;
          aptidao_id?: string | null;
          created_at?: string | null;
          data_aplicacao?: string | null;
          especie_id?: string | null;
          fase?: string | null;
          fazenda_id?: string | null;
          id?: string;
          produto_id?: string | null;
          quantidade_dose?: number | null;
          sanidade_id?: string | null;
          tenant_id?: string | null;
          valor_total_aplicado?: number | null;
          valor_unitario_aplicado?: number | null;
        };
        Relationships: [
          {
            foreignKeyName: 'sanidade_animais_animal_id_fkey';
            columns: ['animal_id'];
            isOneToOne: false;
            referencedRelation: 'animais';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'sanidade_animais_animal_id_fkey';
            columns: ['animal_id'];
            isOneToOne: false;
            referencedRelation: 'vw_animais_metricas_dashboard';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'sanidade_animais_animal_id_fkey';
            columns: ['animal_id'];
            isOneToOne: false;
            referencedRelation: 'vw_custeio_cabeca_diario';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'sanidade_animais_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'sanidade_animais_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'produtos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'sanidade_animais_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_abc_curve';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'sanidade_animais_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_rupture_risk';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'sanidade_animais_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_turnover';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'sanidade_animais_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_valuation_summary';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'sanidade_animais_sanidade_id_fkey';
            columns: ['sanidade_id'];
            isOneToOne: false;
            referencedRelation: 'sanidade';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'sanidade_animais_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      solicitacoes_compra: {
        Row: {
          created_at: string | null;
          data_limite: string | null;
          decidido_em: string | null;
          decidido_por: string | null;
          departamento: string | null;
          descricao: string | null;
          fazenda_id: string | null;
          id: string;
          itens: NonNullable<Json>;
          motivo_decisao: string | null;
          prioridade: string | null;
          solicitante: string | null;
          status: string | null;
          tenant_id: string | null;
          titulo: string;
          updated_at: string;
          valor_estimado: number | null;
        };
        ComputedFields: never;
        Insert: {
          created_at?: string | null;
          data_limite?: string | null;
          decidido_em?: string | null;
          decidido_por?: string | null;
          departamento?: string | null;
          descricao?: string | null;
          fazenda_id?: string | null;
          id?: string;
          itens?: NonNullable<Json>;
          motivo_decisao?: string | null;
          prioridade?: string | null;
          solicitante?: string | null;
          status?: string | null;
          tenant_id?: string | null;
          titulo: string;
          updated_at?: string;
          valor_estimado?: number | null;
        };
        Update: {
          created_at?: string | null;
          data_limite?: string | null;
          decidido_em?: string | null;
          decidido_por?: string | null;
          departamento?: string | null;
          descricao?: string | null;
          fazenda_id?: string | null;
          id?: string;
          itens?: NonNullable<Json>;
          motivo_decisao?: string | null;
          prioridade?: string | null;
          solicitante?: string | null;
          status?: string | null;
          tenant_id?: string | null;
          titulo?: string;
          updated_at?: string;
          valor_estimado?: number | null;
        };
        Relationships: [
          {
            foreignKeyName: 'solicitacoes_compra_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'solicitacoes_compra_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      system_settings: {
        Row: {
          bloquear_embarque_carencia: boolean | null;
          brand_color: string | null;
          broadcast_active: boolean | null;
          broadcast_message: string | null;
          favicon_base64: string | null;
          id: number;
          landing_analytics_id: string | null;
          landing_chat_script: string | null;
          landing_contact_email: string | null;
          landing_default_theme: string | null;
          landing_faq_items: Json | null;
          landing_features: Json | null;
          landing_hero_cta: string | null;
          landing_hero_subtitle: string | null;
          landing_hero_title: string | null;
          landing_mockup_image_url: string | null;
          landing_mockup_type: string | null;
          landing_mockup_video_embed: string | null;
          landing_pixel_id: string | null;
          landing_seo_description: string | null;
          landing_seo_keywords: string | null;
          landing_show_faq: boolean | null;
          landing_show_mockup: boolean | null;
          landing_show_ticker: boolean | null;
          landing_social_instagram: string | null;
          landing_social_linkedin: string | null;
          landing_social_youtube: string | null;
          landing_testimonials: Json | null;
          landing_whatsapp: string | null;
          login_hero_subtitle: string | null;
          login_hero_title: string | null;
          login_kpis: Json | null;
          logo_base64: string | null;
          sidebar_bg_color: string | null;
          sidebar_font_color: string | null;
          system_name: string;
          updated_at: string | null;
        };
        ComputedFields: never;
        Insert: {
          bloquear_embarque_carencia?: boolean | null;
          brand_color?: string | null;
          broadcast_active?: boolean | null;
          broadcast_message?: string | null;
          favicon_base64?: string | null;
          id?: number;
          landing_analytics_id?: string | null;
          landing_chat_script?: string | null;
          landing_contact_email?: string | null;
          landing_default_theme?: string | null;
          landing_faq_items?: Json | null;
          landing_features?: Json | null;
          landing_hero_cta?: string | null;
          landing_hero_subtitle?: string | null;
          landing_hero_title?: string | null;
          landing_mockup_image_url?: string | null;
          landing_mockup_type?: string | null;
          landing_mockup_video_embed?: string | null;
          landing_pixel_id?: string | null;
          landing_seo_description?: string | null;
          landing_seo_keywords?: string | null;
          landing_show_faq?: boolean | null;
          landing_show_mockup?: boolean | null;
          landing_show_ticker?: boolean | null;
          landing_social_instagram?: string | null;
          landing_social_linkedin?: string | null;
          landing_social_youtube?: string | null;
          landing_testimonials?: Json | null;
          landing_whatsapp?: string | null;
          login_hero_subtitle?: string | null;
          login_hero_title?: string | null;
          login_kpis?: Json | null;
          logo_base64?: string | null;
          sidebar_bg_color?: string | null;
          sidebar_font_color?: string | null;
          system_name?: string;
          updated_at?: string | null;
        };
        Update: {
          bloquear_embarque_carencia?: boolean | null;
          brand_color?: string | null;
          broadcast_active?: boolean | null;
          broadcast_message?: string | null;
          favicon_base64?: string | null;
          id?: number;
          landing_analytics_id?: string | null;
          landing_chat_script?: string | null;
          landing_contact_email?: string | null;
          landing_default_theme?: string | null;
          landing_faq_items?: Json | null;
          landing_features?: Json | null;
          landing_hero_cta?: string | null;
          landing_hero_subtitle?: string | null;
          landing_hero_title?: string | null;
          landing_mockup_image_url?: string | null;
          landing_mockup_type?: string | null;
          landing_mockup_video_embed?: string | null;
          landing_pixel_id?: string | null;
          landing_seo_description?: string | null;
          landing_seo_keywords?: string | null;
          landing_show_faq?: boolean | null;
          landing_show_mockup?: boolean | null;
          landing_show_ticker?: boolean | null;
          landing_social_instagram?: string | null;
          landing_social_linkedin?: string | null;
          landing_social_youtube?: string | null;
          landing_testimonials?: Json | null;
          landing_whatsapp?: string | null;
          login_hero_subtitle?: string | null;
          login_hero_title?: string | null;
          login_kpis?: Json | null;
          logo_base64?: string | null;
          sidebar_bg_color?: string | null;
          sidebar_font_color?: string | null;
          system_name?: string;
          updated_at?: string | null;
        };
        Relationships: [];
      };
      tenant_config_fiscal: {
        Row: {
          adiantamento_alerta_dias: number | null;
          adiantamento_desconta_limite: boolean;
          adiantamento_lcdpr: string;
          barter_lcdpr: string;
          conta_contabil_adiant_clientes: string | null;
          conta_contabil_adiant_fornecedores: string | null;
          contador_email: string | null;
          contador_nome: string | null;
          funrural_aliquota_compra: number | null;
          funrural_aliquota_venda: number | null;
          funrural_retem_compra: boolean;
          id: string;
          lcdpr_natureza_adiant_despesa: string;
          lcdpr_natureza_adiant_receita: string;
          lcdpr_valor_base: string;
          observacoes: string | null;
          rat_aliquota_compra: number | null;
          regime_tributario: string | null;
          senar_aliquota_compra: number | null;
          tenant_id: string;
          tipo_pessoa: string | null;
          updated_at: string;
          updated_by: string | null;
          usa_lcdpr: boolean;
        };
        ComputedFields: never;
        Insert: {
          adiantamento_alerta_dias?: number | null;
          adiantamento_desconta_limite?: boolean;
          adiantamento_lcdpr?: string;
          barter_lcdpr?: string;
          conta_contabil_adiant_clientes?: string | null;
          conta_contabil_adiant_fornecedores?: string | null;
          contador_email?: string | null;
          contador_nome?: string | null;
          funrural_aliquota_compra?: number | null;
          funrural_aliquota_venda?: number | null;
          funrural_retem_compra?: boolean;
          id?: string;
          lcdpr_natureza_adiant_despesa?: string;
          lcdpr_natureza_adiant_receita?: string;
          lcdpr_valor_base?: string;
          observacoes?: string | null;
          rat_aliquota_compra?: number | null;
          regime_tributario?: string | null;
          senar_aliquota_compra?: number | null;
          tenant_id: string;
          tipo_pessoa?: string | null;
          updated_at?: string;
          updated_by?: string | null;
          usa_lcdpr?: boolean;
        };
        Update: {
          adiantamento_alerta_dias?: number | null;
          adiantamento_desconta_limite?: boolean;
          adiantamento_lcdpr?: string;
          barter_lcdpr?: string;
          conta_contabil_adiant_clientes?: string | null;
          conta_contabil_adiant_fornecedores?: string | null;
          contador_email?: string | null;
          contador_nome?: string | null;
          funrural_aliquota_compra?: number | null;
          funrural_aliquota_venda?: number | null;
          funrural_retem_compra?: boolean;
          id?: string;
          lcdpr_natureza_adiant_despesa?: string;
          lcdpr_natureza_adiant_receita?: string;
          lcdpr_valor_base?: string;
          observacoes?: string | null;
          rat_aliquota_compra?: number | null;
          regime_tributario?: string | null;
          senar_aliquota_compra?: number | null;
          tenant_id?: string;
          tipo_pessoa?: string | null;
          updated_at?: string;
          updated_by?: string | null;
          usa_lcdpr?: boolean;
        };
        Relationships: [
          {
            foreignKeyName: 'tenant_config_fiscal_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: true;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      tenant_security_settings: {
        Row: {
          block_3_attempts: boolean | null;
          force_logout: boolean | null;
          geo_ip_check: boolean | null;
          inactivity_30m: boolean | null;
          maintenance_mode: boolean | null;
          mfa_required: boolean | null;
          min_8_chars: boolean | null;
          multi_device: boolean | null;
          num_letters: boolean | null;
          special_chars: boolean | null;
          tenant_id: string;
          updated_at: string | null;
        };
        ComputedFields: never;
        Insert: {
          block_3_attempts?: boolean | null;
          force_logout?: boolean | null;
          geo_ip_check?: boolean | null;
          inactivity_30m?: boolean | null;
          maintenance_mode?: boolean | null;
          mfa_required?: boolean | null;
          min_8_chars?: boolean | null;
          multi_device?: boolean | null;
          num_letters?: boolean | null;
          special_chars?: boolean | null;
          tenant_id: string;
          updated_at?: string | null;
        };
        Update: {
          block_3_attempts?: boolean | null;
          force_logout?: boolean | null;
          geo_ip_check?: boolean | null;
          inactivity_30m?: boolean | null;
          maintenance_mode?: boolean | null;
          mfa_required?: boolean | null;
          min_8_chars?: boolean | null;
          multi_device?: boolean | null;
          num_letters?: boolean | null;
          special_chars?: boolean | null;
          tenant_id?: string;
          updated_at?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'tenant_security_settings_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: true;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      tenants: {
        Row: {
          created_at: string | null;
          document: string | null;
          email: string | null;
          gateway_ids: Json | null;
          id: string;
          is_demo: boolean | null;
          is_template: boolean | null;
          nome: string;
          plano: string | null;
          settings: Json | null;
          status: string | null;
          type: Database['public']['Enums']['tenantsType'] | null;
          updated_at: string | null;
        };
        ComputedFields: never;
        Insert: {
          created_at?: string | null;
          document?: string | null;
          email?: string | null;
          gateway_ids?: Json | null;
          id?: string;
          is_demo?: boolean | null;
          is_template?: boolean | null;
          nome: string;
          plano?: string | null;
          settings?: Json | null;
          status?: string | null;
          type?: Database['public']['Enums']['tenantsType'] | null;
          updated_at?: string | null;
        };
        Update: {
          created_at?: string | null;
          document?: string | null;
          email?: string | null;
          gateway_ids?: Json | null;
          id?: string;
          is_demo?: boolean | null;
          is_template?: boolean | null;
          nome?: string;
          plano?: string | null;
          settings?: Json | null;
          status?: string | null;
          type?: Database['public']['Enums']['tenantsType'] | null;
          updated_at?: string | null;
        };
        Relationships: [];
      };
      titulos_anexos: {
        Row: {
          caminho: string;
          created_at: string;
          created_by: string | null;
          id: string;
          mime: string | null;
          nome: string;
          tamanho: number | null;
          tenant_id: string;
          titulo_id: string;
          titulo_tipo: string;
        };
        ComputedFields: never;
        Insert: {
          caminho: string;
          created_at?: string;
          created_by?: string | null;
          id?: string;
          mime?: string | null;
          nome: string;
          tamanho?: number | null;
          tenant_id: string;
          titulo_id: string;
          titulo_tipo: string;
        };
        Update: {
          caminho?: string;
          created_at?: string;
          created_by?: string | null;
          id?: string;
          mime?: string | null;
          nome?: string;
          tamanho?: number | null;
          tenant_id?: string;
          titulo_id?: string;
          titulo_tipo?: string;
        };
        Relationships: [
          {
            foreignKeyName: 'titulos_anexos_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      unidades: {
        Row: {
          ativo: boolean | null;
          bairro: string | null;
          cep: string | null;
          cidade: string | null;
          cnpj: string | null;
          cod_mun_ibge: string | null;
          complemento: string | null;
          contador_cpf: string | null;
          contador_crc: string | null;
          contador_email: string | null;
          contador_nome: string | null;
          contador_telefone: string | null;
          created_at: string | null;
          documento: string | null;
          email: string | null;
          endereco: string | null;
          estado: string | null;
          id: string;
          logradouro: string | null;
          nome: string;
          numero: string | null;
          pais: string | null;
          razao_social: string | null;
          socio_cpf: string | null;
          socio_dt_sit_esp: string | null;
          socio_email: string | null;
          socio_ind_sit_esp: number | null;
          socio_nome: string | null;
          socio_telefone: string | null;
          telefone: string | null;
          tenant_id: string | null;
          tipo: string | null;
          tipo_documento: string | null;
          tipo_logradouro: string | null;
        };
        ComputedFields: never;
        Insert: {
          ativo?: boolean | null;
          bairro?: string | null;
          cep?: string | null;
          cidade?: string | null;
          cnpj?: string | null;
          cod_mun_ibge?: string | null;
          complemento?: string | null;
          contador_cpf?: string | null;
          contador_crc?: string | null;
          contador_email?: string | null;
          contador_nome?: string | null;
          contador_telefone?: string | null;
          created_at?: string | null;
          documento?: string | null;
          email?: string | null;
          endereco?: string | null;
          estado?: string | null;
          id?: string;
          logradouro?: string | null;
          nome: string;
          numero?: string | null;
          pais?: string | null;
          razao_social?: string | null;
          socio_cpf?: string | null;
          socio_dt_sit_esp?: string | null;
          socio_email?: string | null;
          socio_ind_sit_esp?: number | null;
          socio_nome?: string | null;
          socio_telefone?: string | null;
          telefone?: string | null;
          tenant_id?: string | null;
          tipo?: string | null;
          tipo_documento?: string | null;
          tipo_logradouro?: string | null;
        };
        Update: {
          ativo?: boolean | null;
          bairro?: string | null;
          cep?: string | null;
          cidade?: string | null;
          cnpj?: string | null;
          cod_mun_ibge?: string | null;
          complemento?: string | null;
          contador_cpf?: string | null;
          contador_crc?: string | null;
          contador_email?: string | null;
          contador_nome?: string | null;
          contador_telefone?: string | null;
          created_at?: string | null;
          documento?: string | null;
          email?: string | null;
          endereco?: string | null;
          estado?: string | null;
          id?: string;
          logradouro?: string | null;
          nome?: string;
          numero?: string | null;
          pais?: string | null;
          razao_social?: string | null;
          socio_cpf?: string | null;
          socio_dt_sit_esp?: string | null;
          socio_email?: string | null;
          socio_ind_sit_esp?: number | null;
          socio_nome?: string | null;
          socio_telefone?: string | null;
          telefone?: string | null;
          tenant_id?: string | null;
          tipo?: string | null;
          tipo_documento?: string | null;
          tipo_logradouro?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'unidades_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      user_drafts: {
        Row: {
          draft_key: string;
          id: string;
          payload: Json | null;
          updated_at: string | null;
          user_id: string | null;
        };
        ComputedFields: never;
        Insert: {
          draft_key: string;
          id?: string;
          payload?: Json | null;
          updated_at?: string | null;
          user_id?: string | null;
        };
        Update: {
          draft_key?: string;
          id?: string;
          payload?: Json | null;
          updated_at?: string | null;
          user_id?: string | null;
        };
        Relationships: [];
      };
      user_views: {
        Row: {
          created_at: string | null;
          filters: NonNullable<Json>;
          id: string;
          name: string;
          page_identifier: string;
          tenant_id: string;
          updated_at: string | null;
          user_id: string | null;
        };
        ComputedFields: never;
        Insert: {
          created_at?: string | null;
          filters?: NonNullable<Json>;
          id?: string;
          name: string;
          page_identifier: string;
          tenant_id: string;
          updated_at?: string | null;
          user_id?: string | null;
        };
        Update: {
          created_at?: string | null;
          filters?: NonNullable<Json>;
          id?: string;
          name?: string;
          page_identifier?: string;
          tenant_id?: string;
          updated_at?: string | null;
          user_id?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'user_views_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      vendas_config: {
        Row: {
          contrato_alcada_valor: number | null;
          tenant_id: string;
          updated_at: string;
          updated_by: string | null;
        };
        ComputedFields: never;
        Insert: {
          contrato_alcada_valor?: number | null;
          tenant_id: string;
          updated_at?: string;
          updated_by?: string | null;
        };
        Update: {
          contrato_alcada_valor?: number | null;
          tenant_id?: string;
          updated_at?: string;
          updated_by?: string | null;
        };
        Relationships: [];
      };
    };
    Views: {
      vw_nota_entrada_pagamento: {
        Row: {
          em_aberto: number | null;
          nota_entrada_id: string | null;
          pago: number | null;
          situacao: string | null;
          tenant_id: string | null;
          total: number | null;
        };
        ComputedFields: never;
        Relationships: [];
      };
      vw_nota_saida_recebimento: {
        Row: {
          em_aberto: number | null;
          nota_saida_id: string | null;
          pago: number | null;
          situacao: string | null;
          tenant_id: string | null;
          total: number | null;
        };
        ComputedFields: never;
        Relationships: [];
      };
      vw_romaneio_recebimento: {
        Row: {
          em_aberto: number | null;
          romaneio_id: string | null;
          pago: number | null;
          situacao: string | null;
          tenant_id: string | null;
          total: number | null;
        };
        ComputedFields: never;
        Relationships: [];
      };
      animal_events_timeline: {
        Row: {
          animal_id: string | null;
          created_at: string | null;
          description: string | null;
          event_date: string | null;
          event_id: string | null;
          event_type: string | null;
          fazenda_id: string | null;
          tenant_id: string | null;
          title: string | null;
        };
        ComputedFields: never;
        Relationships: [];
      };
      profiles_view: {
        Row: {
          base_role: string | null;
          cargo_id: string | null;
          created_at: string | null;
          email: string | null;
          fazendas_permitidas: string[] | null;
          id: string | null;
          mfa_enabled: boolean | null;
          name: string | null;
          perfil_id: string | null;
          profile_name: string | null;
          status: string | null;
          tenant_id: string | null;
        };
        ComputedFields: never;
        Relationships: [
          {
            foreignKeyName: 'profiles_cargo_id_fkey';
            columns: ['cargo_id'];
            isOneToOne: false;
            referencedRelation: 'cargos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'profiles_perfil_id_fkey';
            columns: ['perfil_id'];
            isOneToOne: false;
            referencedRelation: 'perfis_usuario';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'profiles_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      vw_animais_metricas_dashboard: {
        Row: {
          brinco: string | null;
          brinco_eletronico: string | null;
          carencia_abate_ate: string | null;
          castrado: boolean | null;
          categoria: string | null;
          categoria_manual: boolean | null;
          computed_age_months: number | null;
          computed_days_on_farm: number | null;
          computed_dias_abate: number | null;
          computed_gain: number | null;
          computed_gmd: number | null;
          computed_weight: number | null;
          created_at: string | null;
          data_estimada_abate: string | null;
          data_nascimento: string | null;
          data_nascimento_estimada: boolean | null;
          data_ultima_pesagem: string | null;
          deleted_at: string | null;
          em_carencia_abate: boolean | null;
          fase_atual: string | null;
          fazenda_id: string | null;
          finalidade: string | null;
          id: string | null;
          lote_id: string | null;
          mae_brinco: string | null;
          nome: string | null;
          origem: string | null;
          pai_brinco: string | null;
          partos: number | null;
          pasto_id: string | null;
          pelagem: string | null;
          peso_atual: number | null;
          peso_inicial: number | null;
          peso_meta_abate: number | null;
          peso_objetivo: number | null;
          raca: string | null;
          romaneio_id: string | null;
          sanidade_ok: boolean | null;
          sexo: string | null;
          status: string | null;
          tenant_id: string | null;
          valor_compra: number | null;
          valor_venda: number | null;
        };
        ComputedFields: never;
        Relationships: [
          {
            foreignKeyName: 'animais_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'animais_lote_id_fkey';
            columns: ['lote_id'];
            isOneToOne: false;
            referencedRelation: 'lotes';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'animais_lote_id_fkey';
            columns: ['lote_id'];
            isOneToOne: false;
            referencedRelation: 'vw_lotes_simulador';
            referencedColumns: ['lote_id'];
          },
          {
            foreignKeyName: 'animais_pasto_id_fkey';
            columns: ['pasto_id'];
            isOneToOne: false;
            referencedRelation: 'pastos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'animais_romaneio_id_fkey';
            columns: ['romaneio_id'];
            isOneToOne: false;
            referencedRelation: 'romaneios';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'animais_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      vw_creditos_fiscais_compras: {
        Row: {
          credito_destacado_apuravel: number | null;
          credito_presumido: number | null;
          data_entrada: string | null;
          fornecedor: string | null;
          fornecedor_id: string | null;
          mes: string | null;
          nota_id: string | null;
          numero_nota: string | null;
          pct_credito_presumido: number | null;
          produtor_rural_pf: boolean | null;
          regime_tributario: string | null;
          situacao: string | null;
          tenant_id: string | null;
          total_destacado: number | null;
          valor_total: number | null;
          vl_cbs: number | null;
          vl_cofins: number | null;
          vl_ibs: number | null;
          vl_icms: number | null;
          vl_ipi: number | null;
          vl_pis: number | null;
          vl_st: number | null;
        };
        ComputedFields: never;
        Relationships: [
          {
            foreignKeyName: 'notas_entrada_fornecedor_id_fkey';
            columns: ['fornecedor_id'];
            isOneToOne: false;
            referencedRelation: 'parceiros';
            referencedColumns: ['id'];
          },
        ];
      };
      vw_custeio_cabeca_diario: {
        Row: {
          brinco: string | null;
          brinco_eletronico: string | null;
          categoria: string | null;
          computed_age_months: number | null;
          computed_days_on_farm: number | null;
          computed_dias_abate: number | null;
          computed_gain: number | null;
          computed_gmd: number | null;
          computed_weight: number | null;
          created_at: string | null;
          custo_por_arroba: number | null;
          custo_total_acumulado: number | null;
          custo_total_fixo_estimado: number | null;
          custo_total_variavel: number | null;
          data_estimada_abate: string | null;
          data_nascimento: string | null;
          data_ultima_pesagem: string | null;
          deleted_at: string | null;
          fase_atual: string | null;
          fazenda_id: string | null;
          finalidade: string | null;
          id: string | null;
          lote_id: string | null;
          mae_brinco: string | null;
          origem: string | null;
          pai_brinco: string | null;
          pasto_id: string | null;
          pelagem: string | null;
          peso_atual: number | null;
          peso_inicial: number | null;
          peso_meta_abate: number | null;
          peso_objetivo: number | null;
          raca: string | null;
          romaneio_id: string | null;
          sanidade_ok: boolean | null;
          sexo: string | null;
          status: string | null;
          tenant_id: string | null;
          valor_compra: number | null;
          valor_venda: number | null;
        };
        ComputedFields: never;
        Relationships: [
          {
            foreignKeyName: 'animais_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'animais_lote_id_fkey';
            columns: ['lote_id'];
            isOneToOne: false;
            referencedRelation: 'lotes';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'animais_lote_id_fkey';
            columns: ['lote_id'];
            isOneToOne: false;
            referencedRelation: 'vw_lotes_simulador';
            referencedColumns: ['lote_id'];
          },
          {
            foreignKeyName: 'animais_pasto_id_fkey';
            columns: ['pasto_id'];
            isOneToOne: false;
            referencedRelation: 'pastos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'animais_romaneio_id_fkey';
            columns: ['romaneio_id'];
            isOneToOne: false;
            referencedRelation: 'romaneios';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'animais_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      vw_estoque_deposito_saldo: {
        Row: {
          deposito_id: string | null;
          fazenda_id: string | null;
          produto_id: string | null;
          saldo: number | null;
        };
        ComputedFields: never;
        Relationships: [
          {
            foreignKeyName: 'movimentacoes_estoque_deposito_id_fkey';
            columns: ['deposito_id'];
            isOneToOne: false;
            referencedRelation: 'depositos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'movimentacoes_estoque_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'movimentacoes_estoque_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'produtos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'movimentacoes_estoque_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_abc_curve';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'movimentacoes_estoque_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_rupture_risk';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'movimentacoes_estoque_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_turnover';
            referencedColumns: ['produto_id'];
          },
          {
            foreignKeyName: 'movimentacoes_estoque_produto_id_fkey';
            columns: ['produto_id'];
            isOneToOne: false;
            referencedRelation: 'vw_inventory_valuation_summary';
            referencedColumns: ['produto_id'];
          },
        ];
      };
      vw_frota_cpv_vendidos: {
        Row: {
          animais_baixados: number | null;
          cpv_total: number | null;
          despesa_frete_venda: number | null;
          frete_compra_interno_vendidos: number | null;
          maquinario_vendidos: number | null;
          mes: string | null;
          tenant_id: string | null;
        };
        ComputedFields: never;
        Relationships: [];
      };
      vw_frota_custo_maquina: {
        Row: {
          combustivel: number | null;
          custo_hora: number | null;
          custo_por_unidade: number | null;
          custo_total: number | null;
          custo_variavel_por_unidade: number | null;
          data_fim_trecho: string | null;
          data_ini_trecho: string | null;
          depreciacao: number | null;
          dias_janela: number | null;
          dias_trecho: number | null;
          fazenda_id: string | null;
          leituras: number | null;
          litros: number | null;
          manutencao: number | null;
          maquina_id: string | null;
          maquina_nome: string | null;
          maquina_status: string | null;
          motivo_sem_custo: string | null;
          tenant_id: string | null;
          usa_km: boolean | null;
          uso: number | null;
        };
        ComputedFields: never;
        Relationships: [
          {
            foreignKeyName: 'maquinas_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'maquinas_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      vw_frota_estadias_lote: {
        Row: {
          animal_id: string | null;
          fim: string | null;
          ini: string | null;
          lote_id: string | null;
          tenant_id: string | null;
        };
        ComputedFields: never;
        Relationships: [];
      };
      vw_frota_frete_animal: {
        Row: {
          animal_id: string | null;
          custo_rateado: number | null;
          frete_id: string | null;
          lote_id: string | null;
          tenant_id: string | null;
        };
        ComputedFields: never;
        Relationships: [];
      };
      vw_frota_fretes: {
        Row: {
          apontamento_id: string | null;
          cabecas: number | null;
          cliente_id: string | null;
          cliente_nome: string | null;
          conta_pagar_id: string | null;
          conta_receber_id: string | null;
          created_at: string | null;
          custo_por_cabeca: number | null;
          custo_proprio: number | null;
          custo_total: number | null;
          data: string | null;
          destino: string | null;
          fazenda_id: string | null;
          id: string | null;
          lote_id: string | null;
          lote_nome: string | null;
          maquina_id: string | null;
          maquina_nome: string | null;
          margem: number | null;
          observacao: string | null;
          operador: string | null;
          origem: string | null;
          peso_kg: number | null;
          tenant_id: string | null;
          tipo: string | null;
          transportadora_id: string | null;
          transportadora_nome: string | null;
          uso: number | null;
          valor_cobrado: number | null;
          valor_terceiro: number | null;
        };
        ComputedFields: never;
        Relationships: [
          {
            foreignKeyName: 'frota_fretes_apontamento_id_fkey';
            columns: ['apontamento_id'];
            isOneToOne: false;
            referencedRelation: 'frota_apontamentos';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'frota_fretes_cliente_id_fkey';
            columns: ['cliente_id'];
            isOneToOne: false;
            referencedRelation: 'parceiros';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'frota_fretes_conta_pagar_id_fkey';
            columns: ['conta_pagar_id'];
            isOneToOne: false;
            referencedRelation: 'contas_pagar';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'frota_fretes_conta_receber_id_fkey';
            columns: ['conta_receber_id'];
            isOneToOne: false;
            referencedRelation: 'contas_receber';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'frota_fretes_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'frota_fretes_lote_id_fkey';
            columns: ['lote_id'];
            isOneToOne: false;
            referencedRelation: 'lotes';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'frota_fretes_lote_id_fkey';
            columns: ['lote_id'];
            isOneToOne: false;
            referencedRelation: 'vw_lotes_simulador';
            referencedColumns: ['lote_id'];
          },
          {
            foreignKeyName: 'frota_fretes_maquina_id_fkey';
            columns: ['maquina_id'];
            isOneToOne: false;
            referencedRelation: 'maquinas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'frota_fretes_maquina_id_fkey';
            columns: ['maquina_id'];
            isOneToOne: false;
            referencedRelation: 'vw_frota_custo_maquina';
            referencedColumns: ['maquina_id'];
          },
          {
            foreignKeyName: 'frota_fretes_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'frota_fretes_transportadora_id_fkey';
            columns: ['transportadora_id'];
            isOneToOne: false;
            referencedRelation: 'parceiros';
            referencedColumns: ['id'];
          },
        ];
      };
      vw_frota_maquinario_animal: {
        Row: {
          animal_id: string | null;
          apontamento_id: string | null;
          custo_rateado: number | null;
          lote_id: string | null;
          tenant_id: string | null;
        };
        ComputedFields: never;
        Relationships: [];
      };
      vw_frota_operadores: {
        Row: {
          ativo: boolean | null;
          cnh_categoria: string | null;
          cnh_validade: string | null;
          created_at: string | null;
          created_by: string | null;
          dias_cnh: number | null;
          id: string | null;
          nome: string | null;
          observacao: string | null;
          situacao_cnh: string | null;
          telefone: string | null;
          tenant_id: string | null;
        };
        ComputedFields: never;
        Insert: {
          ativo?: boolean | null;
          cnh_categoria?: string | null;
          cnh_validade?: string | null;
          created_at?: string | null;
          created_by?: string | null;
          dias_cnh?: never;
          id?: string | null;
          nome?: string | null;
          observacao?: string | null;
          situacao_cnh?: never;
          telefone?: string | null;
          tenant_id?: string | null;
        };
        Update: {
          ativo?: boolean | null;
          cnh_categoria?: string | null;
          cnh_validade?: string | null;
          created_at?: string | null;
          created_by?: string | null;
          dias_cnh?: never;
          id?: string | null;
          nome?: string | null;
          observacao?: string | null;
          situacao_cnh?: never;
          telefone?: string | null;
          tenant_id?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: 'frota_operadores_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      vw_frota_plano_preventivo: {
        Row: {
          ativo: boolean | null;
          created_at: string | null;
          descricao: string | null;
          dias_restantes: number | null;
          fazenda_id: string | null;
          id: string | null;
          intervalo_dias: number | null;
          intervalo_medidor: number | null;
          maquina_id: string | null;
          maquina_nome: string | null;
          maquina_placa: string | null;
          maquina_status: string | null;
          medidor_atual: number | null;
          os_aberta_id: string | null;
          proxima_data: string | null;
          proximo_medidor: number | null;
          restante_medidor: number | null;
          revisao_base: boolean | null;
          situacao: string | null;
          tenant_id: string | null;
          tipo_medidor: string | null;
          ultima_data: string | null;
          ultimo_medidor: number | null;
          usa_km: boolean | null;
          usado: number | null;
        };
        ComputedFields: never;
        Relationships: [
          {
            foreignKeyName: 'manutencao_planos_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'manutencao_planos_maquina_id_fkey';
            columns: ['maquina_id'];
            isOneToOne: false;
            referencedRelation: 'maquinas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'manutencao_planos_maquina_id_fkey';
            columns: ['maquina_id'];
            isOneToOne: false;
            referencedRelation: 'vw_frota_custo_maquina';
            referencedColumns: ['maquina_id'];
          },
          {
            foreignKeyName: 'manutencao_planos_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      vw_frota_rateio: {
        Row: {
          apontamentos: number | null;
          custo: number | null;
          destino_id: string | null;
          destino_nome: string | null;
          destino_tipo: string | null;
          fazenda_id: string | null;
          horas: number | null;
          km: number | null;
          mes: string | null;
          sem_custo: number | null;
          tenant_id: string | null;
        };
        ComputedFields: never;
        Relationships: [
          {
            foreignKeyName: 'frota_apontamentos_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'frota_apontamentos_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      vw_inventory_abc_curve: {
        Row: {
          cumulative_percentage: number | null;
          curva_abc: string | null;
          custo_unitario: number | null;
          estoque: number | null;
          nome: string | null;
          produto_id: string | null;
          running_total: number | null;
          tenant_id: string | null;
          tenant_total_value: number | null;
          valor_total: number | null;
        };
        ComputedFields: never;
        Relationships: [
          {
            foreignKeyName: 'produtos_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      vw_inventory_events_timeline: {
        Row: {
          created_at: string | null;
          custo_total: number | null;
          deposito_id: string | null;
          description: string | null;
          event_date: string | null;
          event_id: string | null;
          event_type: string | null;
          fazenda_id: string | null;
          produto_id: string | null;
          quantidade: number | null;
          tenant_id: string | null;
          title: string | null;
        };
        ComputedFields: never;
        Relationships: [];
      };
      vw_inventory_rupture_risk: {
        Row: {
          consumo_diario: number | null;
          data_estimada_ruptura: string | null;
          dias_para_ruptura: number | null;
          estoque_atual: number | null;
          estoque_minimo: number | null;
          produto_id: string | null;
          produto_nome: string | null;
          tenant_id: string | null;
        };
        ComputedFields: never;
        Relationships: [
          {
            foreignKeyName: 'produtos_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      vw_inventory_turnover: {
        Row: {
          consumo_medio_diario_hibrido: number | null;
          consumo_medio_diario_historico: number | null;
          produto_id: string | null;
          tenant_id: string | null;
          total_saidas_30d: number | null;
        };
        ComputedFields: never;
        Relationships: [
          {
            foreignKeyName: 'produtos_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      vw_inventory_valuation_summary: {
        Row: {
          categoria_nome: string | null;
          custo_medio: number | null;
          estoque_total: number | null;
          fazenda_id: string | null;
          produto_id: string | null;
          produto_nome: string | null;
          status_estoque: string | null;
          tenant_id: string | null;
          unidade: string | null;
          valor_total_estimado: number | null;
        };
        ComputedFields: never;
        Relationships: [
          {
            foreignKeyName: 'produtos_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'produtos_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
      vw_lotes_simulador: {
        Row: {
          fazenda_id: string | null;
          lote_id: string | null;
          nome: string | null;
          num_animais: number | null;
          peso_medio: number | null;
          tenant_id: string | null;
        };
        ComputedFields: never;
        Relationships: [
          {
            foreignKeyName: 'lotes_fazenda_id_fkey';
            columns: ['fazenda_id'];
            isOneToOne: false;
            referencedRelation: 'fazendas';
            referencedColumns: ['id'];
          },
          {
            foreignKeyName: 'lotes_tenant_id_fkey';
            columns: ['tenant_id'];
            isOneToOne: false;
            referencedRelation: 'tenants';
            referencedColumns: ['id'];
          },
        ];
      };
    };
    Functions: {
      _certificados_chave: { Args: Record<PropertyKey, never>; Returns: string };
      abrir_os_do_plano: {
        Args: { p_plano_id: string; p_tenant_id: string };
        Returns: Json;
      };
      adiantamentos_saldo: {
        Args: { p_parceiro: string; p_tipo: string };
        Returns: number;
      };
      admin_set_user_ban: {
        Args: { banned: boolean; target_user_id: string };
        Returns: undefined;
      };
      apply_health_protocol: { Args: { p_payload: Json }; Returns: undefined };
      apply_nutrition_feed: {
        Args: {
          p_fazenda_id: string;
          p_idempotency_key?: string;
          p_payload: Json;
          p_tenant_id: string;
        };
        Returns: Json;
      };
      assign_animals: {
        Args: {
          p_animal_ids: string[];
          p_date: string;
          p_motivo: string;
          p_target_lot_id: string;
          p_tenant_id: string;
          p_user_id: string;
        };
        Returns: Json;
      };
      atualizar_pedido_venda: {
        Args: { p_id: string; p_itens: Json; p_pedido: Json };
        Returns: Json;
      };
      block_ip_address: {
        Args: { p_ip_address: string; p_reason: string };
        Returns: boolean;
      };
      calculate_cash_flow_summary: {
        Args: { p_fazenda_id?: string; p_tenant_id: string };
        Returns: Json;
      };
      calculate_ebitda: {
        Args: { p_fazenda_id?: string; p_tenant_id: string };
        Returns: number;
      };
      calculate_fleet_consumption: {
        Args: { p_fazenda_id?: string; p_tenant_id: string };
        Returns: Json;
      };
      calculate_fleet_kpis: {
        Args: { p_fazenda_id?: string; p_tenant_id: string };
        Returns: Json;
      };
      calculate_herd_gmd: {
        Args: { p_fazenda_id?: string; p_tenant_id: string };
        Returns: number;
      };
      calculate_lotes_gmd: {
        Args: { p_lote_ids: string[]; p_tenant_id: string };
        Returns: {
          animais_pesados: number;
          gmd: number;
          lote_id: string;
        }[];
      };
      cancel_romaneio: {
        Args: { p_id: string; p_motivo: string; p_tenant_id: string };
        Returns: undefined;
      };
      cancelar_adiantamento: {
        Args: { p_id: string; p_motivo: string };
        Returns: Json;
      };
      cancelar_nota_saida: {
        Args: { p_motivo: string; p_nota_id: string };
        Returns: Json;
      };
      cancelar_protocolo_reprodutivo: {
        Args: { p_motivo?: string; p_protocolo_id: string; p_tenant_id: string };
        Returns: Json;
      };
      certificado_segredos: {
        Args: { p_company_id: string; p_tenant_id: string };
        Returns: {
          pfx_base64: string;
          senha: string;
        }[];
      };
      check_deposito_compatibilidade: {
        Args: { p_deposito_id: string; p_produto_id: string };
        Returns: boolean;
      };
      check_ip_banned: { Args: Record<PropertyKey, never>; Returns: boolean };
      clone_tenant_from_template:
        | { Args: { p_new_tenant_id: string }; Returns: undefined }
        | {
            Args: {
              p_documento: string;
              p_is_demo?: boolean;
              p_new_tenant_id: string;
              p_nome: string;
            };
            Returns: undefined;
          };
      compensar_adiantamento: {
        Args: {
          p_adiantamento: string;
          p_data?: string;
          p_titulo: string;
          p_titulo_tipo: string;
          p_valor: number;
        };
        Returns: Json;
      };
      conclude_romaneio: {
        Args: {
          p_chegada?: Json;
          p_id: string;
          p_tenant_id: string;
          p_tipo_destino: string;
        };
        Returns: undefined;
      };
      concluir_manutencao_frota: { Args: { payload: Json }; Returns: Json };
      coordenadas_validas: { Args: { p_coord: string }; Returns: boolean };
      create_initial_tenant_and_farm: {
        Args: {
          p_cpf_cnpj: string;
          p_farm_name: string;
          p_nome_fantasia: string;
          p_razao_social: string;
          p_tamanho_hectares: number;
          p_telefone: string;
          p_user_id: string;
        };
        Returns: Json;
      };
      criar_pedido_venda: {
        Args: { p_itens: Json; p_pedido: Json };
        Returns: Json;
      };
      decidir_contrato: {
        Args: { p_aprovar: boolean; p_id: string; p_motivo?: string };
        Returns: Json;
      };
      definir_alcada_contrato: { Args: { p_valor: number }; Returns: Json };
      delete_demo_tenant: {
        Args: { target_tenant_id: string };
        Returns: undefined;
      };
      encerrar_ciclo_confinamento: {
        Args: {
          p_data_fim: string;
          p_destino: string;
          p_gta: string;
          p_id: string;
          p_liberar_animais?: boolean;
          p_peso_final: number;
          p_tenant_id: string;
        };
        Returns: Json;
      };
      enforce_single_session: {
        Args: Record<PropertyKey, never>;
        Returns: boolean;
      };
      estornar_conclusao_romaneio: {
        Args: { p_id: string; p_motivo: string; p_tenant_id: string };
        Returns: Json;
      };
      estornar_compensacao: {
        Args: { p_id: string; p_motivo: string };
        Returns: Json;
      };
      estornar_movimentacao: {
        Args: { p_movimentacao_id: string; p_tenant_id: string };
        Returns: Json;
      };
      estornar_movimentacoes_por_origem: {
        Args: { p_origem_destino: string; p_tenant_id: string; p_tipo: string };
        Returns: Json;
      };
      estornar_trato: {
        Args: { p_motivo: string; p_tenant_id: string; p_trato_id: string };
        Returns: Json;
      };
      excluir_abastecimento: {
        Args: { p_id: string; p_tenant_id: string };
        Returns: Json;
      };
      executar_etapa_protocolo: {
        Args: {
          p_aplicados: string[];
          p_data_realizada: string;
          p_etapa_id: string;
          p_farmacos?: Json;
          p_fazenda_id: string;
          p_ia?: Json;
          p_notas: string;
          p_pulados?: Json;
          p_reagendar?: boolean;
          p_resultados?: Json;
          p_tenant_id: string;
        };
        Returns: Json;
      };
      execute_audit_count: {
        Args: { p_auditoria_id: string; p_itens: Json; p_tenant_id: string };
        Returns: undefined;
      };
      execute_stock_transfer: {
        Args: {
          p_deposito_destino: string;
          p_deposito_origem: string;
          p_produto_id: string;
          p_quantidade: number;
          p_responsavel: string;
          p_tenant_id: string;
        };
        Returns: Json;
      };
      financeiro_ajustar_saldo_conta: {
        Args: { p_conta_id: string; p_motivo: string; p_novo_saldo: number };
        Returns: Json;
      };
      financeiro_baixar_titulos: {
        Args: {
          p_conta_id: string;
          p_data: string;
          p_desconto?: number;
          p_ids: string[];
          p_juros?: number;
          p_tipo: string;
        };
        Returns: Json;
      };
      financeiro_conciliar_linha: {
        Args: {
          p_aceitar_diferenca?: boolean;
          p_linha_id: string;
          p_titulo_id: string;
        };
        Returns: Json;
      };
      financeiro_conciliar_linha_varios: {
        Args: { p_linha_id: string; p_titulos: string[] };
        Returns: Json;
      };
      financeiro_conciliar_linha_movimento: {
        Args: { p_linha_id: string; p_movimento_id: string };
        Returns: Json;
      };
      financeiro_conciliar_linha_nova: {
        Args: {
          p_categoria_id: string;
          p_descricao: string;
          p_fazenda_id: string;
          p_linha_id: string;
        };
        Returns: Json;
      };
      financeiro_contratar_financiamento: {
        Args: { p_dados: Json };
        Returns: Json;
      };
      financeiro_criar_parcelado_idem: {
        Args: {
          p_chave: string;
          p_dados: Json;
          p_modo?: string;
          p_parcelas: number;
          p_tipo: string;
        };
        Returns: Json;
      };
      financeiro_criar_parcelado: {
        Args: {
          p_dados: Json;
          p_modo?: string;
          p_parcelas: number;
          p_tipo: string;
        };
        Returns: Json;
      };
      financeiro_custo_por_lote: {
        Args: { p_fazenda_id?: string };
        Returns: {
          cabecas: number;
          custo_por_cabeca: number;
          despesas: number;
          despesas_em_aberto: number;
          lote_id: string;
          lote_nome: string;
          receitas: number;
          resultado: number;
          status: string;
        }[];
      };
      financeiro_desfazer_linha: { Args: { p_linha_id: string }; Returns: Json };
      financeiro_estornar_baixa: {
        Args: { p_id: string; p_motivo: string; p_tipo: string };
        Returns: Json;
      };
      financeiro_ignorar_linha: {
        Args: { p_linha_id: string; p_motivo: string };
        Returns: undefined;
      };
      financeiro_extrato_confronto: {
        Args: { p_conta_id: string };
        Returns: Json;
      };
      financeiro_extrato_saldo_gravar: {
        Args: { p_arquivo?: string; p_conta_id: string; p_data: string; p_saldo: number };
        Returns: undefined;
      };
      financeiro_importar_extrato: {
        Args: { p_arquivo: string; p_conta_id: string; p_linhas: Json };
        Returns: Json;
      };
      financeiro_projecao_vendas: {
        Args: { p_fazenda_id?: string };
        Returns: {
          arrobas: number;
          cabecas: number;
          data_do_lote: boolean;
          data_prevista: string;
          fazenda_id: string;
          gmd_do_lote: boolean;
          gmd_fonte: string;
          gmd_usado: number;
          lote_id: string;
          lote_nome: string;
          peso_atual_medio: number;
          peso_projetado: number;
          preco_arroba: number;
          preco_fonte: string;
          valor_previsto: number;
        }[];
      };
      financeiro_resumo_titulos: {
        Args: { p_fazenda_id?: string; p_tipo: string };
        Returns: Json;
      };
      fmt_brl: { Args: { p: number }; Returns: string };
      fn_addon_total: {
        Args: { p_chave: string; p_tenant: string };
        Returns: number;
      };
      fn_animais_em_carencia_abate: {
        Args: { p_ref?: string; p_tenant_id: string };
        Returns: {
          animal_id: string;
          liberacao: string;
          manejo: string;
        }[];
      };
      fn_animais_no_rebanho: { Args: { p_tenant_id: string }; Returns: number };
      fn_animais_vagas: { Args: { p_tenant_id: string }; Returns: Json };
      fn_carencia_adubacao_dias: {
        Args: { p_tenant_id: string };
        Returns: number;
      };
      fn_categoria_financeira: {
        Args: { p_cor?: string; p_nome: string; p_tenant: string };
        Returns: string;
      };
      fn_compra_desfazer_efeitos: {
        Args: { p_lote_id: string; p_tenant_id: string };
        Returns: Json;
      };
      fn_consumo_por_lote: {
        Args: { p_movimentacao_id: string; p_tenant_id: string };
        Returns: {
          lote: string;
          quantidade: number;
          validade: string;
        }[];
      };
      fn_dias_gestacao: {
        Args: { p_raca: string; p_tenant: string };
        Returns: number;
      };
      fn_dose_para_estoque: {
        Args: {
          p_dose: string;
          p_peso?: number;
          p_produto?: string;
          p_unidade_estoque: string;
        };
        Returns: number;
      };
      fn_fator_kg: { Args: { p_unidade: string }; Returns: number };
      fn_fator_kg_produto: {
        Args: { p_peso_unitario_kg: number; p_unidade: string };
        Returns: number;
      };
      fn_fator_unidade: {
        Args: { p_destino: string; p_origem: string };
        Returns: number;
      };
      fn_frota_categoria_financeira: {
        Args: { p_nome: string; p_tenant: string };
        Returns: string;
      };
      fn_frota_num: { Args: { p_valor: number }; Returns: string };
      fn_frota_recebivel_grava: {
        Args: {
          p_categoria: string;
          p_centro: string;
          p_cliente: string;
          p_conta_id: string;
          p_descricao: string;
          p_fazenda: string;
          p_tenant: string;
          p_valor: number;
          p_vencimento: string;
        };
        Returns: string;
      };
      fn_frota_recebivel_remove: {
        Args: { p_acao: string; p_conta_id: string; p_tenant: string };
        Returns: undefined;
      };
      fn_frota_titulo_grava: {
        Args: {
          p_categoria: string;
          p_centro: string;
          p_conta_id: string;
          p_descricao: string;
          p_fazenda: string;
          p_fornecedor: string;
          p_metodo: string;
          p_tenant: string;
          p_valor: number;
          p_vencimento: string;
        };
        Returns: string;
      };
      fn_frota_titulo_remove: {
        Args: {
          p_acao: string;
          p_conta_id: string;
          p_so_conferir?: boolean;
          p_tenant: string;
        };
        Returns: undefined;
      };
      fn_lgpd_exige_admin: { Args: Record<PropertyKey, never>; Returns: string };
      fn_lote_validar_entrada: {
        Args: {
          p_animal_ids: string[];
          p_lote_id: string;
          p_status_esperado?: string;
          p_tenant_id: string;
        };
        Returns: string;
      };
      fn_maquina_recalcula_situacao: {
        Args: { p_maquina: string; p_tenant: string };
        Returns: undefined;
      };
      fn_maquina_usa_km: { Args: { p_tipo_medidor: string }; Returns: boolean };
      fn_matrizes_inaptas_cobertura: {
        Args: {
          p_animais: string[];
          p_data: string;
          p_regras?: string[];
          p_tenant: string;
        };
        Returns: {
          animal_id: string;
          brinco: string;
          detalhe: string;
          motivo: string;
        }[];
      };
      fn_matrizes_inaptas_mensagem: {
        Args: {
          p_animais: string[];
          p_data: string;
          p_regras: string[];
          p_tenant: string;
        };
        Returns: string;
      };
      fn_nota_entrada_gerar_titulo: {
        Args: {
          p_centro_custo: string;
          p_descricao: string;
          p_fazenda_id: string;
          p_fornecedor_id: string;
          p_metodo: string;
          p_nota_id: string;
          p_tenant_id: string;
          p_tipo_retencao: string;
          p_valor: number;
          p_vencimento: string;
        };
        Returns: undefined;
      };
      fn_os_status_canonico: { Args: { p_status: string }; Returns: string };
      fn_os_tipo_canonico: { Args: { p_tipo: string }; Returns: string };
      fn_pecuaria_parametro: {
        Args: {
          p_chave: string;
          p_max: number;
          p_min: number;
          p_padrao: number;
          p_tenant: string;
        };
        Returns: number;
      };
      fn_pedido_recalcula_status: {
        Args: { p_pedido: string; p_tenant: string };
        Returns: string;
      };
      fn_pode_modulo: {
        Args: { p_acao: string; p_modulo: string };
        Returns: boolean;
      };
      fn_saida_e_descarte: {
        Args: { p_origem_destino: string };
        Returns: boolean;
      };
      fn_saldo_do_lote: {
        Args: {
          p_deposito_id: string;
          p_lote: string;
          p_produto_id: string;
          p_tenant_id: string;
        };
        Returns: number;
      };
      fn_simula_lotes: {
        Args: {
          p_deposito_id: string;
          p_movimentacao_id?: string;
          p_produto_id: string;
          p_tenant_id: string;
        };
        Returns: {
          lote: string;
          papel: string;
          quantidade: number;
          validade: string;
        }[];
      };
      fn_tenant_autorizado: { Args: { p_tenant_id: string }; Returns: boolean };
      fn_unidade_canonica: { Args: { p_unidade: string }; Returns: string };
      fn_unidade_familia: { Args: { p_canonica: string }; Returns: string };
      fn_unidade_fator_base: { Args: { p_canonica: string }; Returns: number };
      fn_usuario_auth_info: {
        Args: { p_id: string };
        Returns: {
          inativo: boolean;
          mfa_ativo: boolean;
        }[];
      };
      frota_frete_excluir: { Args: { p_id: string }; Returns: undefined };
      frota_frete_salvar_idem: { Args: { p: Json; p_chave: string }; Returns: string };
      registrar_nota_saida_idem: {
        Args: { p_chave: string; p_itens?: Json; p_nota: Json; p_titulos?: Json };
        Returns: Json;
      };
      frota_frete_salvar: { Args: { p: Json }; Returns: string };
      generate_auto_purchase_request: {
        Args: {
          p_fazenda_id: string;
          p_produto_id: string;
          p_tenant_id: string;
        };
        Returns: string;
      };
      gerar_conta_pagar_abastecimento: {
        Args: {
          p_id: string;
          p_metodo?: string;
          p_tenant_id: string;
          p_vencimento: string;
        };
        Returns: Json;
      };
      gerar_conta_pagar_manutencao: {
        Args: {
          p_conta_bancaria?: string;
          p_documento?: string;
          p_fornecedor_id: string;
          p_id: string;
          p_metodo?: string;
          p_tenant_id: string;
          p_vencimento: string;
        };
        Returns: Json;
      };
      gerar_solicitacao_compra_lote: {
        Args: {
          p_produto_ids: string[];
          p_tenant_id: string;
          p_user_id: string;
        };
        Returns: Json;
      };
      get_abc_curve: {
        Args: { p_tenant_id: string; p_warehouse_id?: string };
        Returns: Json;
      };
      get_animais_em_carencia: {
        Args: { p_fazenda_id?: string; p_tenant_id: string };
        Returns: {
          animal_id: string;
          brinco: string;
          dias_restantes: number;
          fazenda_id: string;
          liberacao: string;
          lote_id: string;
          manejo: string;
        }[];
      };
      get_animal_stats: {
        Args: { p_fazenda_id?: string; p_tenant_id: string };
        Returns: Json;
      };
      get_animal_timeline: {
        Args: { p_animal_id: string; p_limit?: number };
        Returns: Json;
      };
      get_auth_tenant: { Args: Record<PropertyKey, never>; Returns: string };
      get_average_weight_latest: {
        Args: { p_fazenda_id?: string; p_limit?: number; p_tenant_id: string };
        Returns: number;
      };
      get_banking_consolidated_balance: {
        Args: { p_fazenda_id?: string; p_tenant_id: string };
        Returns: Json;
      };
      get_certificados_digitais: {
        Args: { p_tenant_id: string };
        Returns: {
          cnpj_cpf: string;
          company_id: string;
          created_at: string;
          data_vencimento: string;
          id: string;
          tem_arquivo: boolean;
          tem_senha: boolean;
          tenant_id: string;
          titular: string;
          updated_at: string;
        }[];
      };
      get_company_global_metrics: {
        Args: { p_tenant_id: string };
        Returns: Json;
      };
      get_dashboard_carencia_animais: {
        Args: { p_fazenda_id?: string; p_limite?: number; p_tenant_id: string };
        Returns: Json;
      };
      get_dashboard_custeio: {
        Args: {
          p_custo_fixo_dia?: number;
          p_fazenda_id?: string;
          p_preco_arroba?: number;
          p_rendimento_pct?: number;
          p_tenant_id: string;
        };
        Returns: Json;
      };
      get_dashboard_gmd: {
        Args: { p_dias?: number; p_fazenda_id?: string; p_tenant_id: string };
        Returns: Json;
      };
      get_dashboard_resumo: {
        Args: { p_fazenda_id?: string; p_tenant_id: string };
        Returns: Json;
      };
      get_dashboard_silo: {
        Args: { p_fazenda_id?: string; p_tenant_id: string };
        Returns: Json;
      };
      get_default_tenant: { Args: Record<PropertyKey, never>; Returns: string };
      get_esg_carbon_balance: {
        Args: { p_fazenda_id?: string; p_tenant_id: string };
        Returns: Json;
      };
      get_finance_summary:
        | {
            Args: {
              p_fazenda_id?: string;
              p_table_name: string;
              p_tenant_id: string;
            };
            Returns: {
              record_count: number;
              status: string;
              total_value: number;
            }[];
          }
        | {
            Args: { p_fazenda_id?: string; p_tenant_id: string };
            Returns: Json;
          };
      get_fleet_fuel_kpis: {
        Args: { p_fazenda_id?: string; p_tenant_id: string };
        Returns: {
          gasto_total: number;
          preco_medio: number;
          total_abastecimentos: number;
          total_litros: number;
        }[];
      };
      get_herd_total_weight: {
        Args: { p_fazenda_id?: string; p_tenant_id: string };
        Returns: number;
      };
      get_herd_weekly_performance: {
        Args: { p_days?: number; p_fazenda_id?: string; p_tenant_id: string };
        Returns: Json;
      };
      get_ia_monte_carlo_projection: {
        Args: { p_fazenda_id?: string; p_tenant_id: string };
        Returns: Json;
      };
      get_inventory_dashboard_stats: {
        Args: { p_fazenda_id?: string; p_tenant_id: string };
        Returns: Json;
      };
      get_inventory_health: {
        Args: { p_fazenda_id?: string; p_tenant_id: string };
        Returns: Json;
      };
      get_inventory_kpis: {
        Args: { p_fazenda_id?: string; p_tenant_id: string };
        Returns: Json;
      };
      get_lot_weight_performance: {
        Args: { p_fazenda_id?: string; p_lote_id?: string; p_tenant_id: string };
        Returns: Json;
      };
      get_lotes_estoque: {
        Args: {
          p_fazenda_id?: string;
          p_produto_id?: string;
          p_tenant_id: string;
        };
        Returns: {
          deposito_id: string;
          dias_para_vencer: number;
          lote: string;
          produto_id: string;
          produto_nome: string;
          quantidade: number;
          validade: string;
        }[];
      };
      get_manutencao_stats: {
        Args: { p_fazenda_id?: string; p_tenant_id: string };
        Returns: Json;
      };
      get_my_tenant_id: { Args: Record<PropertyKey, never>; Returns: string };
      get_nutricao_indicadores: {
        Args: { p_fazenda_id?: string; p_tenant_id: string };
        Returns: Json;
      };
      get_paddock_lotation_summary: {
        Args: { p_fazenda_id?: string; p_tenant_id: string };
        Returns: Json;
      };
      get_paddock_support_capacity: {
        Args: { p_fazenda_id?: string; p_tenant_id: string };
        Returns: Json;
      };
      get_purchase_summary: {
        Args: { p_fazenda_id?: string; p_tenant_id: string };
        Returns: Json;
      };
      get_reproductive_stats: {
        Args: { p_fazenda_id?: string; p_tenant_id: string };
        Returns: Json;
      };
      get_saas_global_metrics: {
        Args: Record<PropertyKey, never>;
        Returns: Json;
      };
      get_saldo_insumos_deposito: {
        Args: {
          p_deposito_id: string;
          p_produto_ids: string[];
          p_tenant_id: string;
        };
        Returns: {
          fator_kg: number;
          produto_id: string;
          saldo: number;
          saldo_kg: number;
          unidade: string;
        }[];
      };
      get_sales_performance: {
        Args: { p_fazenda_id?: string; p_tenant_id: string };
        Returns: Json;
      };
      get_sanitary_coverage: {
        Args: { p_fazenda_id?: string; p_tenant_id: string };
        Returns: Json;
      };
      get_silo_autonomy: {
        Args: { p_fazenda_id?: string; p_tenant_id: string };
        Returns: number;
      };
      get_stock_coverage: {
        Args: { p_tenant_id: string; p_warehouse_id?: string };
        Returns: Json;
      };
      get_tenant_storage_usage: {
        Args: { p_tenant_id: string };
        Returns: number;
      };
      get_total_bank_balance: { Args: { p_tenant_id: string }; Returns: number };
      get_total_inventory_value: {
        Args: { p_fazenda_id?: string; p_tenant_id: string };
        Returns: number;
      };
      get_tratos_resumo: {
        Args: {
          p_busca?: string;
          p_dieta_id?: string;
          p_fazenda_id?: string;
          p_limit?: number;
          p_tenant_id: string;
        };
        Returns: {
          animais: number;
          animal_id: string;
          brinco: string;
          created_at: string;
          data_consumo: string;
          deposito_id: string;
          deposito_nome: string;
          dieta_id: string;
          dieta_nome: string;
          lote_id: string;
          lote_nome: string;
          quantidade_kg: number;
          raca: string;
          trato_id: string;
          valor_total: number;
        }[];
      };
      iniciar_protocolo_reprodutivo: {
        Args: {
          p_animais: string[];
          p_data_fim_monta: string;
          p_data_inicio: string;
          p_etapas: Json;
          p_farm_id: string;
          p_nome: string;
          p_observacoes: string;
          p_tecnico_resp: string;
          p_template_id: string;
          p_tenant_id: string;
          p_tipo: string;
          p_touro_id: string;
        };
        Returns: Json;
      };
      is_admin_check: { Args: Record<PropertyKey, never>; Returns: boolean };
      lgpd_anonimizar_parceiro: {
        Args: { p_motivo: string; p_parceiro_id: string };
        Returns: Json;
      };
      lgpd_exportar_parceiro: { Args: { p_parceiro_id: string }; Returns: Json };
      lgpd_registrar_consentimento: {
        Args: {
          p_base_legal: string;
          p_concedido: boolean;
          p_finalidade: string;
          p_observacao?: string;
          p_parceiro_id: string;
        };
        Returns: string;
      };
      liberar_quarentena_vencida: {
        Args: { p_tenant_id: string };
        Returns: Json;
      };
      margem_romaneio: { Args: { p_romaneio: string }; Returns: Json };
      market_ultima_coleta: {
        Args: Record<PropertyKey, never>;
        Returns: {
          executed_at: string;
          indicators_failed: number;
          indicators_ok: number;
          status: string;
        }[];
      };
      parse_dose_numeric: { Args: { p_dose: string }; Returns: number };
      pasto_carencia_fim: {
        Args: {
          p_carencia_ate: string;
          p_dias_adubacao?: number;
          p_fertilizacao: string;
        };
        Returns: string;
      };
      process_fifo_movement: {
        Args: {
          p_deposito_id: string;
          p_fazenda_id: string;
          p_origem_destino: string;
          p_produto_id: string;
          p_quantidade: number;
          p_responsavel: string;
          p_tenant_id: string;
          p_tipo: string;
          p_valor_unitario: number;
        };
        Returns: undefined;
      };
      process_romaneio_embarque: {
        Args: { p_fazenda_id: string; p_payload: Json; p_tenant_id: string };
        Returns: string;
      };
      processar_entrada_nfe: { Args: { payload: Json }; Returns: string };
      processar_lote_pendente: {
        Args: {
          p_animal_ids: string[];
          p_data_recebimento: string;
          p_lote_id: string;
          p_motivo: string;
          p_peso_medio_entrada: number;
          p_tenant_id: string;
          p_user_id: string;
        };
        Returns: Json;
      };
      proximo_numero_documento: {
        Args: { p_tenant: string; p_tipo: string };
        Returns: string;
      };
      rebuild_kardex_fn: {
        Args: {
          p_deposito_id: string;
          p_produto_id: string;
          p_tenant_id: string;
        };
        Returns: undefined;
      };
      recalcular_fase_reprodutiva: {
        Args: { p_animal_id: string; p_tenant_id: string };
        Returns: undefined;
      };
      recalcular_sanidade_animais_batch: {
        Args: { p_tenant_id?: string };
        Returns: Json;
      };
      receber_barter: {
        Args: { p_deposito?: string; p_id: string };
        Returns: Json;
      };
      register_health_event: {
        Args: { p_fazenda_id: string; p_payload: Json; p_tenant_id: string };
        Returns: undefined;
      };
      register_new_tenant: {
        Args: {
          p_cidade?: string;
          p_company_name: string;
          p_document?: string;
          p_email: string;
          p_estado?: string;
          p_full_name: string;
          p_plano?: string;
          p_telefone?: string;
          p_user_id: string;
        };
        Returns: undefined;
      };
      register_pasture_renovation_step: {
        Args: { p_fazenda_id: string; p_payload: Json; p_tenant_id: string };
        Returns: undefined;
      };
      register_reproduction_event: {
        Args: {
          p_animal_id: string;
          p_event_id?: string;
          p_insert_payload: Json;
          p_produtos: Json;
          p_repro_payload: Json;
          p_resultado: string;
        };
        Returns: string;
      };
      register_reproduction_event_idem: {
        Args: {
          p_animal_id: string;
          p_chave: string;
          p_insert_payload: Json;
          p_produtos: Json;
          p_repro_payload: Json;
          p_resultado: string;
        };
        Returns: Json;
      };
      register_reproduction_events_batch: {
        Args: { p_eventos: Json; p_insert_payload: Json };
        Returns: number;
      };
      registrar_abastecimento: { Args: { payload: Json }; Returns: Json };
      registrar_abastecimento_com_titulo: {
        Args: { payload: Json };
        Returns: Json;
      };
      registrar_acerto_romaneio: {
        Args: { p_acerto: Json; p_id: string; p_tenant_id: string };
        Returns: Json;
      };
      registrar_adiantamento_idem: {
        Args: {
          p_chave: string;
          p_conta: string;
          p_contrato?: string;
          p_data: string;
          p_descricao?: string;
          p_fazenda?: string;
          p_parceiro: string;
          p_tipo: string;
          p_valor: number;
        };
        Returns: Json;
      };
      registrar_adiantamento: {
        Args: {
          p_conta: string;
          p_contrato?: string;
          p_data: string;
          p_descricao?: string;
          p_fazenda?: string;
          p_parceiro: string;
          p_tipo: string;
          p_valor: number;
        };
        Returns: Json;
      };
      registrar_movimentacao_estoque: { Args: { payload: Json }; Returns: Json };
      registrar_nota_saida: {
        Args: { p_itens?: Json; p_nota: Json; p_titulos?: Json };
        Returns: Json;
      };
      relocate_animals: {
        Args: {
          p_animal_ids: string[];
          p_date: string;
          p_gta_confirmada?: boolean;
          p_motivo: string;
          p_source_lot_id: string;
          p_target_lot_id: string;
          p_tenant_id: string;
          p_user_id: string;
        };
        Returns: Json;
      };
      relocate_animals_idem: {
        Args: {
          p_animal_ids: string[];
          p_chave: string;
          p_date: string;
          p_gta_confirmada?: boolean;
          p_motivo: string;
          p_source_lot_id: string;
          p_target_lot_id: string;
          p_tenant_id: string;
          p_user_id: string;
        };
        Returns: Json;
      };
      reproducao_criar_bezerro: {
        Args: {
          p_animal_id: string;
          p_data: string;
          p_payload: Json;
          p_tenant_id: string;
        };
        Returns: undefined;
      };
      reproducao_estornar_produtos: {
        Args: { p_event_id: string; p_tenant_id: string };
        Returns: undefined;
      };
      rpc_apply_bulk_management: {
        Args: {
          p_animal_ids: string[];
          p_fazenda_id: string;
          p_payload: Json;
          p_tenant_id: string;
          p_tipo_manejo: string;
        };
        Returns: undefined;
      };
      rpc_baixar_animal: {
        Args: {
          p_animal_ids: string[];
          p_causa?: string;
          p_data: string;
          p_motivo?: string;
          p_tenant_id: string;
          p_tipo: string;
        };
        Returns: Json;
      };
      rpc_bulk_animal_management: {
        Args: {
          p_animal_ids: string[];
          p_new_lote_id?: string;
          p_new_weight?: number;
          p_tenant_id: string;
          p_weight_date?: string;
        };
        Returns: undefined;
      };
      rpc_cancelar_compra_animais: {
        Args: { p_lote_id: string; p_tenant_id: string };
        Returns: Json;
      };
      rpc_concluir_compra_animais: {
        Args: {
          p_data_chegada?: string;
          p_lote_id: string;
          p_mortos?: string[];
          p_pasto_id?: string;
          p_peso_chegada_kg?: number;
          p_tenant_id: string;
        };
        Returns: Json;
      };
      rpc_confirm_health_event: {
        Args: { p_fazenda_id: string; p_id: string; p_tenant_id: string };
        Returns: undefined;
      };
      rpc_delete_health_event: {
        Args: { p_id: string; p_tenant_id: string };
        Returns: undefined;
      };
      rpc_delete_reproduction_event: {
        Args: { p_event_id: string; p_tenant_id: string };
        Returns: undefined;
      };
      rpc_excluir_compra_animais: {
        Args: { p_lote_id: string; p_tenant_id: string };
        Returns: Json;
      };
      rpc_excluir_nota_entrada: {
        Args: { p_nota_id: string; p_tenant_id: string };
        Returns: Json;
      };
      rpc_excluir_parceiro: {
        Args: { p_parceiro_id: string; p_tenant_id: string };
        Returns: Json;
      };
      rpc_importar_animais: {
        Args: { p_fazenda_id: string; p_linhas: Json; p_tenant_id: string };
        Returns: Json;
      };
      rpc_registrar_compra_animais: {
        Args: {
          p_animais: Json;
          p_contas?: Json;
          p_lote: Json;
          p_nota?: Json;
          p_tenant_id: string;
        };
        Returns: Json;
      };
      rpc_registrar_nota_entrada: {
        Args: {
          p_contas?: Json;
          p_itens: Json;
          p_nota: Json;
          p_tenant_id: string;
        };
        Returns: Json;
      };
      rpc_soft_delete_animal: {
        Args: { p_id: string; p_tenant_id: string };
        Returns: undefined;
      };
      rpc_soft_delete_confinamento: {
        Args: { p_id: string; p_tenant_id: string };
        Returns: undefined;
      };
      rpc_soft_delete_dieta: {
        Args: { p_id: string; p_tenant_id: string };
        Returns: undefined;
      };
      rpc_soft_delete_evento_reprodutivo: {
        Args: { p_id: string; p_tenant_id: string };
        Returns: undefined;
      };
      rpc_soft_delete_pasto: {
        Args: { p_id: string; p_tenant_id: string };
        Returns: undefined;
      };
      rpc_soft_delete_pesagem: {
        Args: { p_id: string; p_tenant_id: string };
        Returns: undefined;
      };
      salvar_contagem_parcial: {
        Args: { p_auditoria_id: string; p_itens: Json; p_tenant_id: string };
        Returns: number;
      };
      salvar_manutencao_frota: { Args: { payload: Json }; Returns: Json };
      salvar_protocolo_sanitario_template: {
        Args: {
          p_categoria: string;
          p_descricao: string;
          p_etapas: Json;
          p_fazenda_id: string;
          p_nome: string;
          p_template_id: string;
        };
        Returns: string;
      };
      salvar_protocolo_template: {
        Args: {
          p_descricao: string;
          p_etapas: Json;
          p_nome: string;
          p_template_id: string;
          p_tipo: string;
        };
        Returns: string;
      };
      sanidade_calendario_pendencias: {
        Args: { p_dias_aviso?: number };
        Returns: {
          animal_id: string;
          brinco: string;
          item_id: string;
          item_nome: string;
          lote_id: string;
          obrigatoria: boolean;
          situacao: string;
          ultima_aplicacao: string;
          vencimento: string;
        }[];
      };
      sanidade_listar_filtrado: {
        Args: {
          p_aba_protocolos: boolean;
          p_apenas_bloqueados: boolean;
          p_data_fim: string;
          p_data_ini: string;
          p_fazenda_id: string;
          p_hoje: string;
          p_limit: number;
          p_min_carencia: number;
          p_offset: number;
          p_status: string;
          p_tenant_id: string;
          p_termo: string;
          p_tipos: string[];
        };
        Returns: Json;
      };
      seed_ncms_tenant: { Args: { p_tenant_id: string }; Returns: number };
      suspend_user_account: {
        Args: { p_action: string; p_user_id: string };
        Returns: boolean;
      };
      transfer_inventory_transaction: {
        Args: {
          p_custo_unitario: number;
          p_data_movimentacao: string;
          p_deposito_destino: string;
          p_deposito_origem: string;
          p_fazenda_id: string;
          p_produto_id: string;
          p_quantidade: number;
          p_responsavel: string;
          p_tenant_id: string;
        };
        Returns: Json;
      };
      transit_romaneio: {
        Args: { p_id: string; p_tenant_id: string };
        Returns: undefined;
      };
      update_romaneio_dados: {
        Args: { p_dados: Json; p_id: string; p_tenant_id: string };
        Returns: undefined;
      };
      upsert_certificado_digital: {
        Args: {
          p_cnpj_cpf: string;
          p_company_id: string;
          p_data_vencimento: string;
          p_existing_id?: string;
          p_pfx_base64: string;
          p_senha: string;
          p_tenant_id: string;
          p_titular: string;
        };
        Returns: string;
      };
      validar_cliente_para_venda: {
        Args: { p_cliente: string };
        Returns: undefined;
      };
      verificar_credito_cliente: {
        Args: { p_cliente: string; p_valor: number };
        Returns: Json;
      };
    };
    Enums: {
      tenantsType: 'CPF' | 'CNPJ';
    };
    CompositeTypes: {
      [_ in never]: never;
    };
  };
};

type DatabaseWithoutInternals = Omit<Database, '__InternalSupabase'>;

type DefaultSchema = DatabaseWithoutInternals[Extract<keyof Database, 'public'>];

export type Tables<
  DefaultSchemaTableNameOrOptions extends
    | keyof (DefaultSchema['Tables'] & DefaultSchema['Views'])
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals;
  }
    ? keyof (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions['schema']]['Tables'] &
        DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions['schema']]['Views'])
    : never = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals;
}
  ? (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions['schema']]['Tables'] &
      DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions['schema']]['Views'])[TableName] extends {
      Row: infer R;
    }
    ? R
    : never
  : DefaultSchemaTableNameOrOptions extends keyof (DefaultSchema['Tables'] & DefaultSchema['Views'])
    ? (DefaultSchema['Tables'] & DefaultSchema['Views'])[DefaultSchemaTableNameOrOptions] extends {
        Row: infer R;
      }
      ? R
      : never
    : never;

export type TablesInsert<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema['Tables']
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals;
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions['schema']]['Tables']
    : never = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals;
}
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions['schema']]['Tables'][TableName] extends {
      Insert: infer I;
    }
    ? I
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema['Tables']
    ? DefaultSchema['Tables'][DefaultSchemaTableNameOrOptions] extends {
        Insert: infer I;
      }
      ? I
      : never
    : never;

export type TablesUpdate<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema['Tables']
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals;
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions['schema']]['Tables']
    : never = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals;
}
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions['schema']]['Tables'][TableName] extends {
      Update: infer U;
    }
    ? U
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema['Tables']
    ? DefaultSchema['Tables'][DefaultSchemaTableNameOrOptions] extends {
        Update: infer U;
      }
      ? U
      : never
    : never;

export type Enums<
  DefaultSchemaEnumNameOrOptions extends
    | keyof DefaultSchema['Enums']
    | { schema: keyof DatabaseWithoutInternals },
  EnumName extends DefaultSchemaEnumNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals;
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions['schema']]['Enums']
    : never = never,
> = DefaultSchemaEnumNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals;
}
  ? DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions['schema']]['Enums'][EnumName]
  : DefaultSchemaEnumNameOrOptions extends keyof DefaultSchema['Enums']
    ? DefaultSchema['Enums'][DefaultSchemaEnumNameOrOptions]
    : never;

export type CompositeTypes<
  PublicCompositeTypeNameOrOptions extends
    | keyof DefaultSchema['CompositeTypes']
    | { schema: keyof DatabaseWithoutInternals },
  CompositeTypeName extends PublicCompositeTypeNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals;
  }
    ? keyof DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions['schema']]['CompositeTypes']
    : never = never,
> = PublicCompositeTypeNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals;
}
  ? DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions['schema']]['CompositeTypes'][CompositeTypeName]
  : PublicCompositeTypeNameOrOptions extends keyof DefaultSchema['CompositeTypes']
    ? DefaultSchema['CompositeTypes'][PublicCompositeTypeNameOrOptions]
    : never;

export const Constants = {
  graphql_public: {
    Enums: {},
  },
  public: {
    Enums: {
      tenantsType: ['CPF', 'CNPJ'],
    },
  },
} as const;
