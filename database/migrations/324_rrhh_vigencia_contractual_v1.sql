-- Vigencia contractual de cuentas internas. No se inventan fechas históricas.
BEGIN;
CREATE SCHEMA rrhh_contratos_privado;
REVOKE ALL ON SCHEMA rrhh_contratos_privado FROM PUBLIC,anon,authenticated;
ALTER TABLE public.rrhh_trabajadores ADD COLUMN requiere_vigencia_contractual boolean NOT NULL DEFAULT false;
ALTER TABLE public.rrhh_trabajadores ALTER COLUMN requiere_vigencia_contractual SET DEFAULT true;

CREATE TABLE rrhh_contratos_privado.contratos (
 id_contrato bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 id_trabajador bigint NOT NULL REFERENCES public.rrhh_trabajadores(id_trabajador),
 modalidad text NOT NULL CHECK(modalidad IN ('DETERMINADO','INDETERMINADO')),
 fecha_inicio date NOT NULL,
 fecha_fin date,
 fecha_terminacion date,
 motivo text NOT NULL CHECK(length(btrim(motivo)) BETWEEN 1 AND 1000),
 id_usuario_registro bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 fecha_registro timestamptz NOT NULL DEFAULT now(),
 CHECK(isfinite(fecha_inicio) AND (fecha_fin IS NULL OR isfinite(fecha_fin))),
 CHECK((modalidad='DETERMINADO' AND fecha_fin IS NOT NULL AND fecha_fin>=fecha_inicio)
    OR (modalidad='INDETERMINADO' AND fecha_fin IS NULL)),
 UNIQUE(id_trabajador,fecha_inicio)
);
CREATE INDEX contratos_periodo_idx ON rrhh_contratos_privado.contratos(id_trabajador,fecha_inicio,fecha_fin);
CREATE TABLE rrhh_contratos_privado.bloqueos (
 id_bloqueo bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 id_usuario bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 id_trabajador bigint NOT NULL REFERENCES public.rrhh_trabajadores(id_trabajador),
 version_bloqueo bigint NOT NULL,
 fecha_bloqueo timestamptz NOT NULL DEFAULT now(),
 fecha_resolucion timestamptz,
 resultado text
);
CREATE UNIQUE INDEX bloqueo_contractual_abierto ON rrhh_contratos_privado.bloqueos(id_usuario) WHERE fecha_resolucion IS NULL;
ALTER TABLE rrhh_contratos_privado.contratos ENABLE ROW LEVEL SECURITY;
ALTER TABLE rrhh_contratos_privado.bloqueos ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ALL TABLES IN SCHEMA rrhh_contratos_privado FROM PUBLIC,anon,authenticated,sigi_app_user;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA rrhh_contratos_privado FROM PUBLIC,anon,authenticated,sigi_app_user;

CREATE FUNCTION rrhh_contratos_privado.hoy() RETURNS date LANGUAGE sql STABLE
 SET search_path=pg_catalog,pg_temp AS $$ SELECT (now() AT TIME ZONE 'America/Lima')::date $$;
CREATE FUNCTION rrhh_contratos_privado.vigente(p_trabajador bigint,p_dia date) RETURNS boolean
 LANGUAGE sql STABLE SET search_path=pg_catalog,pg_temp AS $$
 SELECT EXISTS(SELECT 1 FROM rrhh_contratos_privado.contratos c
 WHERE c.id_trabajador=p_trabajador AND c.fecha_inicio<=p_dia
 AND (c.fecha_fin IS NULL OR c.fecha_fin>=p_dia) AND (c.fecha_terminacion IS NULL OR c.fecha_terminacion>p_dia))
$$;
-- Mantiene la semántica anterior para clientes y expedientes históricos.
-- Es invocada por login, refresh, activación/creación de cuentas y validación JWT.
CREATE OR REPLACE FUNCTION public.fn_seguridad_acceso_laboral_permitido(p_id_persona bigint)
 RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
 SET search_path=pg_catalog,public,pg_temp AS $$
 SELECT p_id_persona IS NOT NULL AND NOT EXISTS(
  SELECT 1 FROM public.rrhh_trabajadores t
  LEFT JOIN public.cfg_estados_trabajador et USING(id_estado_trabajador)
  WHERE t.id_persona=p_id_persona AND (
   et.codigo IS DISTINCT FROM 'ACTIVO' OR et.activo IS DISTINCT FROM true
   OR (t.requiere_vigencia_contractual AND NOT rrhh_contratos_privado.vigente(t.id_trabajador,rrhh_contratos_privado.hoy()))
  )
 )
$$;

CREATE FUNCTION rrhh_contratos_privado.validar(p_modalidad text,p_inicio date,p_fin date,p_motivo text) RETURNS void
 LANGUAGE plpgsql SET search_path=pg_catalog,pg_temp AS $$
 BEGIN
  IF p_modalidad IS NULL OR p_modalidad NOT IN ('DETERMINADO','INDETERMINADO')
   OR p_inicio IS NULL OR NOT isfinite(p_inicio)
   OR (p_modalidad='DETERMINADO' AND (p_fin IS NULL OR NOT isfinite(p_fin) OR p_fin<p_inicio))
   OR (p_modalidad='INDETERMINADO' AND p_fin IS NOT NULL)
   OR length(coalesce(btrim(p_motivo),'')) NOT BETWEEN 1 AND 1000
  THEN RAISE EXCEPTION 'CONTRATO_DATOS_INVALIDOS'; END IF;
 END $$;

-- Registro atómico dentro del procedimiento de alta existente (sin cambiar firma,
-- permisos, validación de identidad ni las respuestas anteriores).
DO $patch$
DECLARE d text; a text; b text;
BEGIN
 d:=replace(pg_get_functiondef('public.sp_rrhh_registrar_trabajador(bigint,jsonb)'::regprocedure),chr(13),'');
 a:='    v_personal := p_datos->''informacionPersonal'';';
 b:='    INTO v_id_trabajador, v_codigo_trabajador;';
 IF strpos(d,a)=0 OR strpos(d,b)=0 OR strpos(d,'rrhh_contratos_privado')>0 THEN
  RAISE EXCEPTION 'El procedimiento de alta no corresponde a la versión esperada';
 END IF;
 d:=replace(d,a,$insert$
    IF jsonb_typeof(p_datos->'contratoLaboral') IS DISTINCT FROM 'object' THEN
        p_estado:='DATOS_INVALIDOS'; p_mensaje:='Registra la vigencia contractual.'; RETURN;
    END IF;
    BEGIN
      PERFORM rrhh_contratos_privado.validar(
        p_datos#>>'{contratoLaboral,modalidad}',
        (p_datos#>>'{informacionLaboral,fechaIngreso}')::date,
        nullif(p_datos#>>'{contratoLaboral,fechaFin}','')::date,
        coalesce(nullif(btrim(p_datos#>>'{contratoLaboral,motivo}'),''),'Contratación inicial'));
    EXCEPTION WHEN OTHERS THEN
        p_estado:='DATOS_INVALIDOS'; p_mensaje:='Revisa modalidad y fechas del contrato.'; RETURN;
    END;
$insert$ || a);
 d:=replace(d,b,b || $insert$

    INSERT INTO rrhh_contratos_privado.contratos(id_trabajador,modalidad,fecha_inicio,fecha_fin,motivo,id_usuario_registro)
    VALUES(v_id_trabajador,p_datos#>>'{contratoLaboral,modalidad}',v_fecha_ingreso,
      nullif(p_datos#>>'{contratoLaboral,fechaFin}','')::date,
      coalesce(nullif(btrim(p_datos#>>'{contratoLaboral,motivo}'),''),'Contratación inicial'),p_id_actor);
$insert$);
 EXECUTE d;
END $patch$;

CREATE FUNCTION rrhh_contratos_privado.resumen(p_id bigint) RETURNS jsonb
 LANGUAGE sql STABLE SET search_path=pg_catalog,public,pg_temp AS $$
 SELECT jsonb_build_object('idTrabajador',t.id_trabajador,'idPersona',t.id_persona,
 'estado',CASE
  WHEN NOT t.requiere_vigencia_contractual THEN 'PENDIENTE_REGULARIZACION'
  WHEN et.codigo='CESADO' THEN 'TERMINADO'
  WHEN c.id_contrato IS NULL THEN 'SIN_CONTRATO'
  WHEN c.fecha_inicio>rrhh_contratos_privado.hoy() THEN 'PENDIENTE_INICIO'
  WHEN c.fecha_fin IS NULL THEN 'INDETERMINADO'
  WHEN c.fecha_fin<rrhh_contratos_privado.hoy() THEN 'VENCIDO'
  WHEN c.fecha_fin-rrhh_contratos_privado.hoy()<=30 THEN 'POR_VENCER'
  ELSE 'VIGENTE' END,
 'fechaInicio',c.fecha_inicio,'fechaFin',c.fecha_fin,'modalidad',c.modalidad,
 'fechaIngreso',t.fecha_ingreso,'accesoLaboral',public.fn_seguridad_acceso_laboral_permitido(t.id_persona),
 'siguienteInicio',(SELECT min(n.fecha_inicio) FROM rrhh_contratos_privado.contratos n
   WHERE n.id_trabajador=t.id_trabajador AND n.fecha_terminacion IS NULL AND n.fecha_inicio>rrhh_contratos_privado.hoy()))
 FROM public.rrhh_trabajadores t JOIN public.cfg_estados_trabajador et USING(id_estado_trabajador)
 LEFT JOIN LATERAL (
  SELECT x.* FROM rrhh_contratos_privado.contratos x WHERE x.id_trabajador=t.id_trabajador AND x.fecha_terminacion IS NULL
  ORDER BY CASE WHEN x.fecha_inicio<=rrhh_contratos_privado.hoy() AND (x.fecha_fin IS NULL OR x.fecha_fin>=rrhh_contratos_privado.hoy()) THEN 0
   WHEN x.fecha_inicio<=rrhh_contratos_privado.hoy() THEN 1 ELSE 2 END,
   CASE WHEN x.fecha_inicio<=rrhh_contratos_privado.hoy() THEN x.fecha_inicio END DESC,
   x.fecha_inicio ASC LIMIT 1
 ) c ON true WHERE t.id_trabajador=p_id
$$;
CREATE FUNCTION public.fn_rrhh_contratos_resumen(p_actor bigint) RETURNS jsonb
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
 BEGIN
  IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'hr.view'),false) THEN RAISE EXCEPTION 'CONTRATO_DENEGADO'; END IF;
  RETURN (SELECT coalesce(jsonb_agg(rrhh_contratos_privado.resumen(t.id_trabajador) ORDER BY t.id_trabajador),'[]'::jsonb) FROM public.rrhh_trabajadores t);
 END $$;
CREATE FUNCTION public.fn_rrhh_contratos_historial(p_actor bigint,p_id bigint) RETURNS jsonb
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
 DECLARE r jsonb;
 BEGIN
  IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'hr.view'),false) THEN RAISE EXCEPTION 'CONTRATO_DENEGADO'; END IF;
  r:=rrhh_contratos_privado.resumen(p_id);
  IF r IS NULL THEN RAISE EXCEPTION 'CONTRATO_NO_ENCONTRADO'; END IF;
  RETURN jsonb_build_object('resumen',r,'contratos',(
   SELECT coalesce(jsonb_agg(jsonb_build_object('idContrato',c.id_contrato,'modalidad',c.modalidad,
    'fechaInicio',c.fecha_inicio,'fechaFin',c.fecha_fin,'fechaTerminacion',c.fecha_terminacion,'motivo',c.motivo,'idUsuarioRegistro',c.id_usuario_registro,'fechaRegistro',c.fecha_registro)
    ORDER BY c.fecha_inicio DESC),'[]'::jsonb) FROM rrhh_contratos_privado.contratos c WHERE c.id_trabajador=p_id));
 END $$;

-- Reconciliación idempotente; el control de acceso por fecha no depende del cron.
-- Solo se recuperan cuentas deshabilitadas por esta política, nunca bloqueos manuales.
CREATE FUNCTION rrhh_contratos_privado.reconciliar(p_id bigint) RETURNS void
 LANGUAGE plpgsql SET search_path=pg_catalog,public,pg_temp AS $$
 DECLARE t public.rrhh_trabajadores%ROWTYPE; u public.seg_usuarios%ROWTYPE; b rrhh_contratos_privado.bloqueos%ROWTYPE;
  v_estado text; v_activo int; v_inactivo int; v_vigente boolean; v_version bigint;
 BEGIN
  SELECT * INTO t FROM public.rrhh_trabajadores WHERE id_trabajador=p_id FOR UPDATE;
  IF NOT FOUND OR NOT t.requiere_vigencia_contractual THEN RETURN; END IF;
  SELECT * INTO u FROM public.seg_usuarios WHERE id_persona=t.id_persona FOR UPDATE;
  IF NOT FOUND THEN RETURN; END IF;
  SELECT codigo INTO v_estado FROM public.cfg_estados_usuario WHERE id_estado_usuario=u.id_estado_usuario;
  SELECT id_estado_usuario INTO v_activo FROM public.cfg_estados_usuario WHERE codigo='ACTIVO' AND activo AND permite_acceso;
  SELECT id_estado_usuario INTO v_inactivo FROM public.cfg_estados_usuario WHERE codigo='INACTIVO' AND activo;
  IF v_activo IS NULL OR v_inactivo IS NULL THEN RAISE EXCEPTION 'CONTRATO_CATALOGO_INVALIDO'; END IF;
  v_vigente:=rrhh_contratos_privado.vigente(p_id,rrhh_contratos_privado.hoy());
  SELECT * INTO b FROM rrhh_contratos_privado.bloqueos WHERE id_usuario=u.id_usuario AND fecha_resolucion IS NULL FOR UPDATE;
  IF NOT v_vigente AND v_estado='ACTIVO' THEN
   UPDATE public.seg_usuarios SET id_estado_usuario=v_inactivo,version_sesiones=version_sesiones+1,fecha_actualizacion=now()
    WHERE id_usuario=u.id_usuario RETURNING version_sesiones INTO v_version;
   UPDATE public.seg_sesiones SET fecha_revocacion=now(),motivo_revocacion='VIGENCIA_CONTRACTUAL'
    WHERE id_usuario=u.id_usuario AND fecha_revocacion IS NULL;
   UPDATE public.seg_tokens_recuperacion SET fecha_uso=now() WHERE id_usuario=u.id_usuario AND fecha_uso IS NULL;
   INSERT INTO rrhh_contratos_privado.bloqueos(id_usuario,id_trabajador,version_bloqueo) VALUES(u.id_usuario,p_id,v_version)
    ON CONFLICT(id_usuario) WHERE fecha_resolucion IS NULL DO UPDATE SET version_bloqueo=excluded.version_bloqueo;
  ELSIF v_vigente AND b.id_bloqueo IS NOT NULL AND public.fn_seguridad_acceso_laboral_permitido(t.id_persona) THEN
   IF v_estado='INACTIVO' AND u.version_sesiones=b.version_bloqueo
    AND NOT EXISTS(SELECT 1 FROM public.seg_restricciones_acceso_manual m WHERE m.id_usuario=u.id_usuario AND m.restriccion_activa)
    AND NOT EXISTS(SELECT 1 FROM public.seg_control_estados_laborales_usuario m WHERE m.id_usuario=u.id_usuario AND m.restriccion_laboral_activa)
    AND (u.bloqueado_hasta IS NULL OR u.bloqueado_hasta<=now())
    AND NOT (u.requiere_cambio_password AND u.password_temporal_expira_en IS NOT NULL AND u.password_temporal_expira_en<=now())
    AND (NOT EXISTS(SELECT 1 FROM public.seg_usuarios_roles ur JOIN public.seg_roles r USING(id_rol) WHERE ur.id_usuario=u.id_usuario AND ur.activo AND ur.fecha_revocacion IS NULL AND r.codigo='CLIENTE') OR public.fn_seguridad_cliente_contrato_aprobado_v1(t.id_persona))
    AND EXISTS(SELECT 1 FROM public.seg_usuarios_roles ur JOIN public.seg_roles r USING(id_rol) WHERE ur.id_usuario=u.id_usuario AND ur.activo AND ur.fecha_revocacion IS NULL AND r.activo)
   THEN
    UPDATE public.seg_usuarios SET id_estado_usuario=v_activo,version_sesiones=version_sesiones+1,fecha_actualizacion=now() WHERE id_usuario=u.id_usuario;
    UPDATE public.seg_sesiones SET fecha_revocacion=now(),motivo_revocacion='RENOVACION_CONTRACTUAL' WHERE id_usuario=u.id_usuario AND fecha_revocacion IS NULL;
    UPDATE rrhh_contratos_privado.bloqueos SET fecha_resolucion=now(),resultado='REACTIVADO' WHERE id_bloqueo=b.id_bloqueo;
   ELSE
    UPDATE rrhh_contratos_privado.bloqueos SET fecha_resolucion=now(),resultado='REVISION_MANUAL' WHERE id_bloqueo=b.id_bloqueo;
   END IF;
  END IF;
 END $$;

CREATE FUNCTION public.fn_rrhh_registrar_contrato(p_actor bigint,p_id bigint,p_modalidad text,p_inicio date,p_fin date,p_motivo text) RETURNS jsonb
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
 DECLARE t public.rrhh_trabajadores%ROWTYPE; v_estado text; v_hoy date:=rrhh_contratos_privado.hoy(); v_ultimo_fin date; v_hay boolean; v_vigente boolean;
 BEGIN
  IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'hr.edit'),false) THEN RAISE EXCEPTION 'CONTRATO_DENEGADO'; END IF;
  PERFORM rrhh_contratos_privado.validar(p_modalidad,p_inicio,p_fin,p_motivo);
  SELECT * INTO t FROM public.rrhh_trabajadores WHERE id_trabajador=p_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'CONTRATO_NO_ENCONTRADO'; END IF;
  IF NOT coalesce(public.fn_rrhh_puede_cambiar_estado(p_actor,t.id_persona),false) THEN RAISE EXCEPTION 'CONTRATO_DENEGADO'; END IF;
  SELECT codigo INTO v_estado FROM public.cfg_estados_trabajador WHERE id_estado_trabajador=t.id_estado_trabajador;
  IF v_estado='CESADO' OR p_inicio<t.fecha_ingreso THEN RAISE EXCEPTION 'CONTRATO_DATOS_INVALIDOS'; END IF;
  SELECT count(*)>0,max(fecha_fin) INTO v_hay,v_ultimo_fin FROM rrhh_contratos_privado.contratos WHERE id_trabajador=p_id AND fecha_terminacion IS NULL;
  IF EXISTS(SELECT 1 FROM rrhh_contratos_privado.contratos c WHERE c.id_trabajador=p_id AND c.fecha_terminacion IS NULL
    AND (c.fecha_fin IS NULL OR c.fecha_fin>=p_inicio) AND (p_fin IS NULL OR c.fecha_inicio<=p_fin))
    OR (v_hay AND (v_ultimo_fin IS NULL OR p_inicio<=v_ultimo_fin)) THEN RAISE EXCEPTION 'CONTRATO_SOLAPADO'; END IF;
  v_vigente:=rrhh_contratos_privado.vigente(p_id,v_hoy);
  -- Si existe una interrupción pasada, invalida sesiones antes de permitir la nueva vigencia.
  IF t.requiere_vigencia_contractual AND NOT v_vigente THEN PERFORM rrhh_contratos_privado.reconciliar(p_id); END IF;
  INSERT INTO rrhh_contratos_privado.contratos(id_trabajador,modalidad,fecha_inicio,fecha_fin,motivo,id_usuario_registro)
   VALUES(p_id,p_modalidad,p_inicio,p_fin,btrim(p_motivo),p_actor);
  UPDATE public.rrhh_trabajadores SET requiere_vigencia_contractual=true WHERE id_trabajador=p_id AND NOT requiere_vigencia_contractual;
  PERFORM rrhh_contratos_privado.reconciliar(p_id);
  RETURN public.fn_rrhh_contratos_historial(p_actor,p_id);
 END $$;

CREATE FUNCTION rrhh_contratos_privado.procesar() RETURNS void
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
 DECLARE r record;
 BEGIN
  FOR r IN SELECT t.id_trabajador FROM public.rrhh_trabajadores t
   JOIN public.seg_usuarios u USING(id_persona)
   JOIN public.cfg_estados_usuario e USING(id_estado_usuario)
   WHERE t.requiere_vigencia_contractual AND
    ((e.codigo='ACTIVO' AND NOT rrhh_contratos_privado.vigente(t.id_trabajador,rrhh_contratos_privado.hoy()))
     OR EXISTS(SELECT 1 FROM rrhh_contratos_privado.bloqueos b WHERE b.id_usuario=u.id_usuario AND b.fecha_resolucion IS NULL
       AND rrhh_contratos_privado.vigente(t.id_trabajador,rrhh_contratos_privado.hoy())))
   ORDER BY t.id_trabajador FOR UPDATE OF t SKIP LOCKED
  LOOP PERFORM rrhh_contratos_privado.reconciliar(r.id_trabajador); END LOOP;
 END $$;

-- Impide que una activación directa omita la vigencia contractual.
CREATE FUNCTION rrhh_contratos_privado.validar_activacion() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
 BEGIN
  IF EXISTS(SELECT 1 FROM public.cfg_estados_usuario e WHERE e.id_estado_usuario=NEW.id_estado_usuario AND e.codigo='ACTIVO')
   AND EXISTS(SELECT 1 FROM public.rrhh_trabajadores t WHERE t.id_persona=NEW.id_persona AND t.requiere_vigencia_contractual
      AND NOT rrhh_contratos_privado.vigente(t.id_trabajador,rrhh_contratos_privado.hoy()))
  THEN RAISE EXCEPTION 'CONTRATO_NO_VIGENTE'; END IF;
  RETURN NEW;
 END $$;
CREATE TRIGGER trg_rrhh_contrato_activar BEFORE INSERT OR UPDATE OF id_estado_usuario ON public.seg_usuarios
 FOR EACH ROW EXECUTE FUNCTION rrhh_contratos_privado.validar_activacion();

-- Vista mínima para Usuarios y roles: se conserva el filtro de gestionabilidad del procedimiento.
DO $patch$
DECLARE d text; a text;
BEGIN
 d:=replace(pg_get_functiondef('public.sp_listar_usuarios_seguridad(bigint)'::regprocedure),chr(13),'');
 a:='''gestionable'', public.fn_usuario_objetivo_gestionable(p_id_actor, u.id_usuario)';
 IF strpos(d,a)=0 THEN RAISE EXCEPTION 'El listado de usuarios no corresponde a la versión esperada'; END IF;
 d:=replace(d,a,a || $insert$,
 'contratoLaboral',(SELECT rrhh_contratos_privado.resumen(t.id_trabajador) FROM public.rrhh_trabajadores t WHERE t.id_persona=u.id_persona)$insert$);
 EXECUTE d;
END $patch$;


-- Un cese finaliza la vigencia del periodo activo y de los periodos futuros.
-- Conserva sus fechas originales para auditoría y exige un contrato nuevo al reingresar.
CREATE FUNCTION rrhh_contratos_privado.terminar_por_cese() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
 BEGIN
  IF NEW.id_estado_trabajador IS DISTINCT FROM OLD.id_estado_trabajador
   AND EXISTS(SELECT 1 FROM public.cfg_estados_trabajador e WHERE e.id_estado_trabajador=NEW.id_estado_trabajador AND e.codigo='CESADO')
  THEN
   UPDATE rrhh_contratos_privado.contratos SET fecha_terminacion=coalesce(NEW.fecha_cese,rrhh_contratos_privado.hoy())
    WHERE id_trabajador=NEW.id_trabajador AND fecha_terminacion IS NULL
      AND (fecha_fin IS NULL OR fecha_fin>=coalesce(NEW.fecha_cese,rrhh_contratos_privado.hoy()));
   UPDATE rrhh_contratos_privado.bloqueos SET fecha_resolucion=now(),resultado='CESE_LABORAL'
    WHERE id_trabajador=NEW.id_trabajador AND fecha_resolucion IS NULL;
  END IF;
  RETURN NEW;
 END $$;
CREATE TRIGGER trg_rrhh_contrato_terminar AFTER UPDATE OF id_estado_trabajador ON public.rrhh_trabajadores
 FOR EACH ROW EXECUTE FUNCTION rrhh_contratos_privado.terminar_por_cese();

-- Verifica que la sesión haya comenzado dentro de la cadena contractual continua vigente.
-- Una renovación después de una interrupción no revive JWT ni refresh tokens anteriores,
-- incluso si el job estuvo indisponible durante todo el intervalo.
CREATE FUNCTION public.fn_rrhh_sesion_contractual_permitida(p_persona bigint,p_emitido timestamptz) RETURNS boolean
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
 SELECT public.fn_seguridad_acceso_laboral_permitido(p_persona) AND NOT EXISTS(
  SELECT 1 FROM public.rrhh_trabajadores t WHERE t.id_persona=p_persona AND t.requiere_vigencia_contractual
  AND (p_emitido IS NULL OR p_emitido < coalesce((
   SELECT max(c.fecha_inicio)::timestamp AT TIME ZONE 'America/Lima'
   FROM rrhh_contratos_privado.contratos c
   WHERE c.id_trabajador=t.id_trabajador AND c.fecha_inicio<=rrhh_contratos_privado.hoy()
    AND c.fecha_terminacion IS NULL
    AND NOT EXISTS(
      SELECT 1 FROM rrhh_contratos_privado.contratos ant
      WHERE ant.id_trabajador=t.id_trabajador AND ant.fecha_fin=c.fecha_inicio-1 AND ant.fecha_terminacion IS NULL)
  ),'infinity'::timestamptz))
 )
$$;
CREATE FUNCTION public.fn_seguridad_token_vigente(p_usuario bigint,p_version bigint,p_emitido timestamptz) RETURNS boolean
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
 SELECT public.fn_seguridad_token_vigente(p_usuario,p_version) AND coalesce((
  SELECT public.fn_rrhh_sesion_contractual_permitida(u.id_persona,p_emitido)
  FROM public.seg_usuarios u WHERE u.id_usuario=p_usuario),false)
$$;
REVOKE ALL ON FUNCTION public.fn_rrhh_sesion_contractual_permitida(bigint,timestamptz),public.fn_seguridad_token_vigente(bigint,bigint,timestamptz) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.fn_rrhh_sesion_contractual_permitida(bigint,timestamptz),public.fn_seguridad_token_vigente(bigint,bigint,timestamptz) TO sigi_app_user,sigi_cms_user,service_role;

-- Alertas reales a responsables de RRHH, con deduplicación por periodo y umbral.
INSERT INTO public.cfg_tipos_notificacion(codigo,nombre,descripcion,permite_preferencia)
 VALUES('RRHH_VIGENCIA_CONTRACTUAL','Vigencia contractual','Avisos de vencimiento de contratos laborales',false)
 ON CONFLICT(codigo) DO NOTHING;
CREATE FUNCTION rrhh_contratos_privado.notificar() RETURNS void
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
 DECLARE tipo integer; dia date:=rrhh_contratos_privado.hoy();
 BEGIN
  SELECT id_tipo_notificacion INTO tipo FROM public.cfg_tipos_notificacion WHERE codigo='RRHH_VIGENCIA_CONTRACTUAL' AND activo;
  IF tipo IS NULL THEN RETURN; END IF;
  INSERT INTO public.not_notificaciones(id_persona,id_tipo_notificacion,titulo,mensaje,url_destino,referencia_modulo,referencia_entidad,referencia_id,datos_contexto,clave_deduplicacion)
  SELECT u.id_persona,tipo,
   CASE WHEN c.fecha_fin<dia THEN 'Contrato laboral vencido' ELSE 'Contrato próximo a vencer' END,
   'Trabajador '||t.codigo||': vencimiento '||to_char(c.fecha_fin,'DD/MM/YYYY')||
   CASE WHEN c.fecha_fin<dia THEN '. Acceso laboral no permitido hasta regularizar o renovar.' ELSE '. Quedan '||(c.fecha_fin-dia)::text||' días.' END,
   '/trabajadores','RRHH','CONTRATO_LABORAL',c.id_contrato::text,
   jsonb_build_object('idTrabajador',t.id_trabajador,'idContrato',c.id_contrato,'fechaFin',c.fecha_fin,'dias',c.fecha_fin-dia),
   'rrhh-contrato:'||c.id_contrato||':'||(c.fecha_fin-dia)||':'||u.id_persona
  FROM rrhh_contratos_privado.contratos c
  JOIN public.rrhh_trabajadores t USING(id_trabajador)
  JOIN public.cfg_estados_trabajador et USING(id_estado_trabajador)
  CROSS JOIN public.seg_usuarios u
  JOIN public.cfg_estados_usuario eu ON eu.id_estado_usuario=u.id_estado_usuario
  WHERE t.requiere_vigencia_contractual AND et.codigo<>'CESADO' AND c.fecha_terminacion IS NULL
   AND c.fecha_fin-dia IN (30,15,7,1,-1)
   AND NOT rrhh_contratos_privado.vigente(t.id_trabajador,c.fecha_fin+1)
   AND (c.fecha_fin>=dia OR NOT rrhh_contratos_privado.vigente(t.id_trabajador,dia))
   AND eu.codigo='ACTIVO' AND eu.activo AND eu.permite_acceso
   AND public.fn_seguridad_acceso_laboral_permitido(u.id_persona)
   AND public.fn_usuario_tiene_permiso_seguridad(u.id_usuario,'hr.view')
   AND public.fn_usuario_tiene_permiso_seguridad(u.id_usuario,'hr.edit')
   AND public.fn_usuario_tiene_permiso_seguridad(u.id_usuario,'hr.manage_all')
  ON CONFLICT(clave_deduplicacion) DO NOTHING;
 END $$;


-- No se cambian las asignaciones históricas ni se afecta su liquidación.
-- Impide nuevas asignaciones incluso durante el minuto anterior al job.
CREATE FUNCTION rrhh_contratos_privado.validar_asignacion_asesor() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
 BEGIN
  IF TG_OP='UPDATE' THEN
   IF NEW.id_asesor IS NOT DISTINCT FROM OLD.id_asesor THEN RETURN NEW; END IF;
  END IF;
  IF EXISTS(SELECT 1 FROM public.com_asesores a JOIN public.rrhh_trabajadores t USING(id_persona)
      WHERE a.id_asesor=NEW.id_asesor AND t.requiere_vigencia_contractual
       AND NOT rrhh_contratos_privado.vigente(t.id_trabajador,rrhh_contratos_privado.hoy()))
  THEN RAISE EXCEPTION 'ASESOR_INVALIDO|El contrato laboral del asesor no está vigente.'; END IF;
  RETURN NEW;
 END $$;
CREATE TRIGGER trg_crm_asesor_vigencia_contractual BEFORE INSERT OR UPDATE OF id_asesor ON public.com_asignaciones_prospecto
 FOR EACH ROW EXECUTE FUNCTION rrhh_contratos_privado.validar_asignacion_asesor();

REVOKE ALL ON ALL FUNCTIONS IN SCHEMA rrhh_contratos_privado FROM PUBLIC,anon,authenticated,sigi_app_user;
REVOKE ALL ON FUNCTION public.fn_rrhh_contratos_resumen(bigint),public.fn_rrhh_contratos_historial(bigint,bigint),public.fn_rrhh_registrar_contrato(bigint,bigint,text,date,date,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.fn_rrhh_contratos_resumen(bigint),public.fn_rrhh_contratos_historial(bigint,bigint),public.fn_rrhh_registrar_contrato(bigint,bigint,text,date,date,text) TO sigi_app_user;
-- Supabase pg_cron ya procesa las suspensiones laborales. Este job es independiente.
SELECT cron.schedule('rrhh-vigencia-contractual','* * * * *','SELECT rrhh_contratos_privado.procesar();');
SELECT cron.schedule('rrhh-avisos-contractuales','*/15 * * * *','SELECT rrhh_contratos_privado.notificar();');
COMMIT;
