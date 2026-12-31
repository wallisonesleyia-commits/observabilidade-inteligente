-- Observabilidade Inteligente: estrutura do banco (PostgreSQL + pgvector)
create extension if not exists vector with schema extensions;

create table documents (
  id text primary key,
  title text not null,
  category text not null,
  content text not null,
  updated_at timestamptz not null default now()
);

create table knowledge_chunks (
  id bigint generated always as identity primary key,
  document_id text not null references documents(id) on delete cascade,
  chunk_index int not null,
  section text not null,
  content text not null,
  embedding extensions.vector(384) not null,
  fts tsvector generated always as (to_tsvector('portuguese', section || ' ' || content)) stored,
  unique (document_id, chunk_index)
);
create index knowledge_chunks_fts_idx on knowledge_chunks using gin (fts);
create index knowledge_chunks_embedding_idx on knowledge_chunks using hnsw (embedding extensions.vector_cosine_ops);

create table execution_logs (
  id bigint generated always as identity primary key,
  workflow_name text not null,
  status text not null check (status in ('success', 'error')),
  error_code text,
  message text,
  duration_ms int not null,
  started_at timestamptz not null
);
create index execution_logs_lookup_idx on execution_logs (workflow_name, started_at desc);

create table incidents (
  id bigint generated always as identity primary key,
  title text not null,
  category text not null,
  severity text not null check (severity in ('baixa', 'media', 'alta', 'critica')),
  status text not null default 'aberto' check (status in ('aberto', 'resolvido')),
  workflow_name text,
  description text not null,
  root_cause text,
  resolution text,
  opened_at timestamptz not null default now(),
  resolved_at timestamptz
);

create table operators (
  telegram_id bigint primary key,
  name text not null,
  role text not null check (role in ('viewer', 'approver'))
);

create table agent_runs (
  id uuid primary key default gen_random_uuid(),
  execution_id text,
  operator_id bigint,
  question text,
  status text not null check (status in ('success', 'insufficient', 'error')),
  category text,
  severity text,
  confidence numeric,
  answer jsonb,
  sources text[] not null default '{}',
  tools_used text[] not null default '{}',
  top_similarity numeric,
  duration_ms int,
  error_node text,
  error_message text,
  feedback smallint check (feedback in (-1, 1)),
  created_at timestamptz not null default now()
);
create index agent_runs_created_idx on agent_runs (created_at desc);

create table action_requests (
  id uuid primary key default gen_random_uuid(),
  run_id uuid not null references agent_runs(id) on delete cascade,
  action_type text not null check (action_type in ('abrir_incidente', 'reprocessar_execucoes')),
  payload jsonb not null,
  status text not null default 'pendente' check (status in ('pendente', 'executada', 'rejeitada', 'expirada', 'duplicada')),
  decided_by bigint,
  decided_at timestamptz,
  result text,
  created_at timestamptz not null default now()
);

create table workflow_errors (
  id bigint generated always as identity primary key,
  workflow_name text,
  execution_id text,
  node_name text,
  message text,
  created_at timestamptz not null default now()
);

-- Busca híbrida: combina ranking vetorial e textual por Reciprocal Rank Fusion.
-- Os termos são unidos com OR porque perguntas em linguagem natural raramente casam com AND.
create function hybrid_search(query_text text, query_embedding extensions.vector(384), match_count int default 5)
returns jsonb language sql stable set search_path = public, extensions as $$
  with q as (
    select replace(plainto_tsquery('portuguese', query_text)::text, '&', '|')::tsquery as tsq
  ), semantic as (
    select id, 1 - (embedding <=> query_embedding) as similarity,
           row_number() over (order by embedding <=> query_embedding) as rnk
    from knowledge_chunks order by embedding <=> query_embedding limit 20
  ), lexical as (
    select k.id, row_number() over (order by ts_rank_cd(k.fts, q.tsq) desc) as rnk
    from knowledge_chunks k, q where k.fts @@ q.tsq
    order by ts_rank_cd(k.fts, q.tsq) desc limit 20
  ), fused as (
    select coalesce(s.id, l.id) as id, s.similarity, l.rnk is not null as text_match,
           coalesce(1.0 / (60 + s.rnk), 0) + coalesce(1.0 / (60 + l.rnk), 0) as score
    from semantic s full join lexical l on l.id = s.id
    order by score desc limit least(match_count, 10)
  )
  select jsonb_build_object(
    'top_similarity', round(max(f.similarity)::numeric, 4),
    'text_matches', count(*) filter (where f.text_match),
    'chunks', coalesce(jsonb_agg(jsonb_build_object(
      'document_id', d.id, 'title', d.title, 'section', k.section, 'content', k.content,
      'similarity', round(f.similarity::numeric, 4), 'text_match', f.text_match
    ) order by f.score desc), '[]'::jsonb))
  from fused f join knowledge_chunks k on k.id = f.id join documents d on d.id = k.document_id;
$$;

create function replace_chunks(p_chunks jsonb)
returns jsonb language plpgsql set search_path = public, extensions as $$
declare v_count int;
begin
  delete from knowledge_chunks where document_id in (select c->>'document_id' from jsonb_array_elements(p_chunks) c);
  insert into knowledge_chunks (document_id, chunk_index, section, content, embedding)
  select c->>'document_id', (c->>'chunk_index')::int, c->>'section', c->>'content', (c->'embedding')::text::vector
  from jsonb_array_elements(p_chunks) c;
  get diagnostics v_count = row_count;
  return jsonb_build_object('chunks_indexed', v_count);
end $$;

create function query_logs(p_workflow text default null, p_hours int default 24)
returns jsonb language sql stable set search_path = public as $$
  with base as (
    select * from execution_logs
    where started_at > now() - make_interval(hours => least(greatest(p_hours, 1), 168))
      and (coalesce(p_workflow, '') = '' or workflow_name ilike '%' || p_workflow || '%')
  )
  select jsonb_build_object(
    'periodo_horas', least(greatest(p_hours, 1), 168),
    'resumo', coalesce((select jsonb_agg(t) from (
      select workflow_name, count(*) as total, count(*) filter (where status = 'error') as falhas,
             round(100.0 * count(*) filter (where status = 'error') / count(*), 1) as taxa_falha_pct,
             round(avg(duration_ms)) as duracao_media_ms
      from base group by 1 order by 3 desc) t), '[]'::jsonb),
    'erros_por_codigo', coalesce((select jsonb_agg(t) from (
      select workflow_name, error_code, count(*) as ocorrencias, min(started_at) as primeira, max(started_at) as ultima,
             max(message) as mensagem
      from base where status = 'error' group by 1, 2 order by 3 desc limit 10) t), '[]'::jsonb));
$$;

create function search_incidents(p_term text default null)
returns jsonb language sql stable set search_path = public as $$
  select coalesce(jsonb_agg(t), '[]'::jsonb) from (
    select id, title, category, severity, status, workflow_name, description, root_cause, resolution, opened_at, resolved_at
    from incidents
    where coalesce(p_term, '') = ''
       or to_tsvector('portuguese', concat_ws(' ', title, category, replace(workflow_name, '-', ' '), description, root_cause))
          @@ replace(plainto_tsquery('portuguese', replace(p_term, '-', ' '))::text, '&', '|')::tsquery
    order by opened_at desc limit 8) t;
$$;

create function get_metrics(p_days int default 7)
returns jsonb language sql stable set search_path = public as $$
  with r as (select * from agent_runs where created_at > now() - make_interval(days => p_days)),
       a as (select * from action_requests where created_at > now() - make_interval(days => p_days))
  select jsonb_build_object(
    'periodo_dias', p_days,
    'execucoes', (select count(*) from r),
    'sucesso', (select count(*) from r where status = 'success'),
    'informacao_insuficiente', (select count(*) from r where status = 'insufficient'),
    'falhas', (select count(*) from r where status = 'error'),
    'taxa_sucesso_pct', (select round(100.0 * count(*) filter (where status <> 'error') / nullif(count(*), 0), 1) from r),
    'tempo_medio_ms', (select round(avg(duration_ms)) from r where status <> 'error'),
    'tempo_p95_ms', (select round(percentile_cont(0.95) within group (order by duration_ms)) from r where status <> 'error'),
    'confianca_media', (select round(avg(confidence), 2) from r where status = 'success'),
    'respostas_com_fonte_pct', (select round(100.0 * count(*) filter (where cardinality(sources) > 0) / nullif(count(*), 0), 1) from r where status = 'success'),
    'avaliacoes_positivas', (select count(*) from r where feedback = 1),
    'avaliacoes_negativas', (select count(*) from r where feedback = -1),
    'acoes_pendentes', (select count(*) from a where status = 'pendente'),
    'acoes_executadas', (select count(*) from a where status = 'executada'),
    'acoes_rejeitadas', (select count(*) from a where status = 'rejeitada'),
    'erros_de_workflow', (select count(*) from workflow_errors where created_at > now() - make_interval(days => p_days)));
$$;

create function get_operator(p_telegram_id bigint)
returns jsonb language sql stable set search_path = public as $$
  select jsonb_build_object('role', coalesce((select role from operators where telegram_id = p_telegram_id), 'none'));
$$;

create function record_run(p_run jsonb, p_action jsonb default null)
returns jsonb language plpgsql set search_path = public as $$
declare v_run uuid; v_action uuid;
begin
  insert into agent_runs (execution_id, operator_id, question, status, category, severity, confidence, answer, sources,
                          tools_used, top_similarity, duration_ms, error_node, error_message)
  values (p_run->>'execution_id', (p_run->>'operator_id')::bigint, left(p_run->>'question', 2000), p_run->>'status',
          p_run->>'category', p_run->>'severity', (p_run->>'confidence')::numeric, p_run->'answer',
          array(select jsonb_array_elements_text(coalesce(p_run->'sources', '[]'::jsonb))),
          array(select jsonb_array_elements_text(coalesce(p_run->'tools_used', '[]'::jsonb))),
          (p_run->>'top_similarity')::numeric, (p_run->>'duration_ms')::int, p_run->>'error_node', left(p_run->>'error_message', 1000))
  returning id into v_run;

  if jsonb_typeof(p_action) = 'object' then
    insert into action_requests (run_id, action_type, payload)
    values (v_run, p_action->>'type', p_action) returning id into v_action;
  end if;
  return jsonb_build_object('run_id', v_run, 'action_id', v_action);
end $$;

create function record_feedback(p_run_id uuid, p_operator_id bigint, p_value int)
returns jsonb language plpgsql set search_path = public as $$
begin
  update agent_runs set feedback = p_value where id = p_run_id and operator_id = p_operator_id;
  return jsonb_build_object('ok', found, 'message', case when found then 'Avaliação registrada. Obrigado!' else 'Não foi possível registrar.' end);
end $$;

-- Única porta de execução de ações: confere papel, estado e validade na mesma transação.
create function decide_action(p_action_id uuid, p_operator_id bigint, p_approve boolean)
returns jsonb language plpgsql set search_path = public as $$
declare a action_requests; v_result text; v_incident bigint; v_count int;
begin
  if not exists (select 1 from operators where telegram_id = p_operator_id and role = 'approver') then
    return jsonb_build_object('ok', false, 'message', 'Você não tem permissão para decidir esta ação.');
  end if;

  select * into a from action_requests where id = p_action_id for update;
  if not found then
    return jsonb_build_object('ok', false, 'message', 'Ação não encontrada.');
  elsif a.status <> 'pendente' then
    return jsonb_build_object('ok', false, 'message', 'Esta ação já foi ' || a.status || '.');
  elsif a.created_at < now() - interval '24 hours' then
    update action_requests set status = 'expirada' where id = a.id;
    return jsonb_build_object('ok', false, 'message', 'O pedido expirou. Faça a consulta novamente.');
  end if;

  if p_approve and a.action_type = 'abrir_incidente' then
    -- O lock evita que duas aprovações simultâneas abram incidentes repetidos.
    perform pg_advisory_xact_lock(hashtext('incidente:' || (a.payload->>'workflow_name')));
    select id into v_incident from incidents
    where workflow_name = a.payload->>'workflow_name' and status = 'aberto' order by id desc limit 1;
    if found then
      v_result := 'O incidente #' || v_incident || ' já está aberto para este workflow. Nada foi criado.';
      update action_requests set status = 'duplicada', decided_by = p_operator_id, decided_at = now(), result = v_result where id = a.id;
      return jsonb_build_object('ok', false, 'message', v_result);
    end if;
  end if;

  if not p_approve then
    v_result := 'Ação rejeitada. Nada foi alterado.';
  elsif a.action_type = 'abrir_incidente' then
    insert into incidents (title, category, severity, workflow_name, description)
    values (a.payload->>'title', a.payload->>'category', a.payload->>'severity', a.payload->>'workflow_name', a.payload->>'description')
    returning id into v_incident;
    v_result := 'Incidente #' || v_incident || ' aberto.';
  else
    select count(*) into v_count from execution_logs
    where workflow_name = a.payload->>'workflow_name' and status = 'error' and started_at > now() - interval '24 hours';
    v_result := 'Simulação: ' || v_count || ' execuções com falha de "' || (a.payload->>'workflow_name') || '" seriam reprocessadas.';
  end if;

  update action_requests set status = case when p_approve then 'executada' else 'rejeitada' end,
    decided_by = p_operator_id, decided_at = now(), result = v_result where id = a.id;
  return jsonb_build_object('ok', true, 'message', v_result);
end $$;

create function log_workflow_error(p_workflow text, p_execution text, p_node text, p_message text)
returns jsonb language sql set search_path = public as $$
  insert into workflow_errors (workflow_name, execution_id, node_name, message)
  values (p_workflow, p_execution, p_node, left(p_message, 1000)) returning jsonb_build_object('id', id);
$$;

-- Acesso somente pelo backend: RLS sem políticas e sem permissões para chaves públicas.
do $$ declare t text; begin
  foreach t in array array['documents','knowledge_chunks','execution_logs','incidents','operators','agent_runs','action_requests','workflow_errors'] loop
    execute format('alter table public.%I enable row level security', t);
  end loop;
end $$;
revoke all on all tables in schema public from anon, authenticated;
revoke execute on all functions in schema public from public, anon, authenticated;
grant all on all tables in schema public to service_role;
grant usage on all sequences in schema public to service_role;
grant execute on all functions in schema public to service_role;
