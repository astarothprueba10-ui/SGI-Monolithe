-- 259: TEA contractual para nuevas versiones; TNA equivalente interna para motores existentes.
-- No cambia políticas publicadas, snapshots, cuotas ni saldos. Publicación sigue bajo TOTP.
BEGIN;
SET LOCAL lock_timeout='5s';
ALTER TABLE public.cfg_fin_politicas_versiones ALTER COLUMN tasa_nominal_anual_pct TYPE numeric(16,12);
ALTER TABLE public.cfg_fin_politicas_versiones ADD COLUMN tasa_efectiva_anual_pct numeric(16,12);
ALTER TABLE public.cfg_fin_politicas_versiones ADD CONSTRAINT ck_fin_tasa_efectiva_consistente CHECK(
 tasa_efectiva_anual_pct IS NULL OR (tasa_efectiva_anual_pct BETWEEN 0 AND 100
 AND tasa_nominal_anual_pct=round((power(1+tasa_efectiva_anual_pct/100,1::numeric/12)-1)*1200,12)));
CREATE OR REPLACE FUNCTION public.fn_fin_normalizar_borrador_v1(p_json jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_clave text; v_sep numeric; v_min numeric; v_max numeric; v_fija numeric; v_tasa numeric; v_tea numeric;
 v_cuotas_min integer; v_cuotas_max integer; v_dias integer;
 v_modo text; v_motivo text;
BEGIN
 IF p_json IS NULL OR jsonb_typeof(p_json)<>'object' THEN
   RAISE EXCEPTION 'BORRADOR_INVALIDO|Se requiere una propuesta financiera completa.';
 END IF;
 FOR v_clave IN SELECT jsonb_object_keys(p_json) LOOP
   IF v_clave NOT IN ('montoSeparacion','modoInicial','inicialMinima','inicialMaxima','inicialFija',
     'tasaNominalAnualPct','tasaEfectivaAnualPct','cuotasMin','cuotasMax','diasVencimientoSeparacion',
     'sistemaAmortizacion','moneda','motivoPublicacion') THEN
     RAISE EXCEPTION 'BORRADOR_INVALIDO|La propuesta contiene un campo desconocido: %',v_clave;
   END IF;
 END LOOP;
 IF NOT (p_json ?& ARRAY['montoSeparacion','modoInicial',
       'cuotasMin','cuotasMax','diasVencimientoSeparacion','sistemaAmortizacion',
       'moneda','motivoPublicacion']) THEN
   RAISE EXCEPTION 'BORRADOR_INVALIDO|Faltan campos financieros obligatorios.';
 END IF;
 BEGIN
   v_sep := (p_json->>'montoSeparacion')::numeric;
   IF p_json ? 'tasaEfectivaAnualPct' THEN
     IF p_json ? 'tasaNominalAnualPct' THEN RAISE EXCEPTION 'BORRADOR_INVALIDO|Indique únicamente la TEA.'; END IF;
     v_tea := (p_json->>'tasaEfectivaAnualPct')::numeric;
     IF v_tea IS NULL OR v_tea::text IN ('NaN','Infinity','-Infinity') OR v_tea<0 OR v_tea>100 OR v_tea<>round(v_tea,12) THEN
       RAISE EXCEPTION 'BORRADOR_INVALIDO|TEA fuera de rango o precisión.';
     END IF;
     v_tasa := round((power(1+v_tea/100,1::numeric/12)-1)*1200,12);
   ELSE
     v_tasa := (p_json->>'tasaNominalAnualPct')::numeric;
   END IF;
   v_cuotas_min := (p_json->>'cuotasMin')::integer;
   v_cuotas_max := (p_json->>'cuotasMax')::integer;
   v_dias := (p_json->>'diasVencimientoSeparacion')::integer;
   v_min := CASE WHEN p_json->>'inicialMinima' IS NOT NULL THEN (p_json->>'inicialMinima')::numeric END;
   v_max := CASE WHEN p_json->>'inicialMaxima' IS NOT NULL THEN (p_json->>'inicialMaxima')::numeric END;
   v_fija := CASE WHEN p_json->>'inicialFija' IS NOT NULL THEN (p_json->>'inicialFija')::numeric END;
 EXCEPTION WHEN invalid_text_representation OR numeric_value_out_of_range THEN
   RAISE EXCEPTION 'BORRADOR_INVALIDO|Formato numérico incorrecto.';
 END;
 v_modo := p_json->>'modoInicial';
 v_motivo := btrim(coalesce(p_json->>'motivoPublicacion',''));
 IF v_sep IS NULL OR v_sep::text IN ('NaN','Infinity','-Infinity') OR v_sep<=0 OR v_sep>999999999999.99 OR v_sep<>round(v_sep,2)
    OR v_tasa IS NULL OR v_tasa::text IN ('NaN','Infinity','-Infinity') OR v_tasa<0 OR v_tasa>100 OR (v_tea IS NULL AND v_tasa<>round(v_tasa,4))
    OR v_cuotas_min IS NULL OR v_cuotas_max IS NULL
    OR v_cuotas_min NOT BETWEEN 1 AND 120 OR v_cuotas_max NOT BETWEEN v_cuotas_min AND 120
    OR v_dias IS NULL OR v_dias NOT BETWEEN 1 AND 90
    OR v_modo IS NULL OR v_modo NOT IN ('MINIMA','RANGO','FIJA')
    OR p_json->>'sistemaAmortizacion' IS DISTINCT FROM 'FRANCES'
    OR p_json->>'moneda' IS DISTINCT FROM 'PEN'
    OR length(v_motivo) NOT BETWEEN 12 AND 500 THEN
   RAISE EXCEPTION 'BORRADOR_INVALIDO|La propuesta no cumple las reglas financieras.';
 END IF;
 IF (v_min IS NOT NULL AND (v_min<v_sep OR v_min>999999999999.99 OR v_min<>round(v_min,2)))
    OR (v_max IS NOT NULL AND (v_max<v_sep OR v_max>999999999999.99 OR v_max<>round(v_max,2)))
    OR (v_fija IS NOT NULL AND (v_fija<v_sep OR v_fija>999999999999.99 OR v_fija<>round(v_fija,2)))
    OR NOT (
      (v_modo='MINIMA' AND v_min IS NOT NULL AND v_max IS NULL AND v_fija IS NULL)
      OR (v_modo='RANGO' AND v_min IS NOT NULL AND v_max IS NOT NULL AND v_max>=v_min AND v_fija IS NULL)
      OR (v_modo='FIJA' AND v_min IS NULL AND v_max IS NULL AND v_fija IS NOT NULL)
    ) THEN
   RAISE EXCEPTION 'BORRADOR_INVALIDO|La inicial debe respetar la modalidad y superar la separación.';
 END IF;
 RETURN jsonb_build_object(
   'montoSeparacion',v_sep,'modoInicial',v_modo,
   'inicialMinima',v_min,'inicialMaxima',v_max,'inicialFija',v_fija,
   'tasaNominalAnualPct',v_tasa,
   'cuotasMin',v_cuotas_min,'cuotasMax',v_cuotas_max,
   'diasVencimientoSeparacion',v_dias,'sistemaAmortizacion','FRANCES',
   'moneda','PEN','motivoPublicacion',v_motivo
 ) || CASE WHEN v_tea IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('tasaEfectivaAnualPct',v_tea) END;
END;
$function$;
CREATE OR REPLACE FUNCTION public.fn_fin_snapshot_politica_v1(p_id bigint)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
 SELECT jsonb_build_object(
   'idPolitica',p.id_politica,'codigo',p.codigo,'version',p.version,
   'vigenteDesde',p.vigente_desde,
   'montoSeparacion',p.monto_separacion,'modoInicial',p.modo_inicial,
   'inicialMinima',p.inicial_minima,'inicialMaxima',p.inicial_maxima,
   'inicialFija',p.inicial_fija,'tasaNominalAnualPct',CASE WHEN p.tasa_efectiva_anual_pct IS NULL THEN round(p.tasa_nominal_anual_pct,4) ELSE p.tasa_nominal_anual_pct END,
   'cuotasMin',p.cuotas_min,'cuotasMax',p.cuotas_max,
   'diasVencimientoSeparacion',p.dias_vencimiento_separacion,
   'sistemaAmortizacion',p.sistema_amortizacion,'moneda',p.moneda
 ) || CASE WHEN p.tasa_efectiva_anual_pct IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('tasaEfectivaAnualPct',p.tasa_efectiva_anual_pct) END
 FROM public.cfg_fin_politicas_versiones p WHERE p.id_politica=p_id
$function$;
CREATE OR REPLACE FUNCTION public.sp_fin_publicar_politica_v1(p_actor bigint, p_version_sesion bigint, p_jti text, p_autorizacion uuid, p_nonce uuid, p_version_esperada integer, p_borrador jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
  v_guard public.cfg_fin_publicacion_control%ROWTYPE;
  v_version_sesion bigint;
  v_actual public.cfg_fin_politicas_versiones%ROWTYPE;
  v_normal jsonb;
  v_anterior jsonb;
  v_hash char(64);
  v_aut public.seg_fin_totp_autorizaciones%ROWTYPE;
  v_cuenta public.seg_fin_totp_cuentas%ROWTYPE;
  v_nuevo bigint;
  v_evento bigint;
  v_scope jsonb; v_proyecto bigint; v_codigo varchar(32):='GENERAL';
  v_modo varchar(8):='PROPIA'; v_version_nueva integer;
BEGIN
  -- Bloquear el interruptor primero evita habilitar o deshabilitar durante la transacción.
  SELECT * INTO v_guard FROM public.cfg_fin_publicacion_control
   WHERE id=1 FOR UPDATE;
  IF NOT FOUND OR v_guard.habilitado IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'PUBLICACION_BLOQUEADA|MFA funcional y autorización operativa pendientes.';
  END IF;
  IF p_actor IS NULL OR p_version_sesion IS NULL OR p_jti IS NULL
     OR length(p_jti) NOT BETWEEN 1 AND 128
     OR p_autorizacion IS NULL OR p_nonce IS NULL OR p_version_esperada IS NULL THEN
    RAISE EXCEPTION 'AUTORIZACION_INVALIDA|Los parámetros de seguridad son obligatorios.';
  END IF;
  SELECT u.version_sesiones INTO v_version_sesion
    FROM public.seg_usuarios u WHERE u.id_usuario=p_actor FOR SHARE;
  IF NOT FOUND OR v_version_sesion IS DISTINCT FROM p_version_sesion
     OR NOT public.fn_fin_gerencia_autorizada_v1(p_actor) THEN
    RAISE EXCEPTION 'ACCESO_DENEGADO|La sesión o el permiso de Gerencia no son vigentes.';
  END IF;
  IF NOT EXISTS (
      SELECT 1 FROM public.seg_usuarios u
      JOIN public.core_personas_contactos c ON c.id_persona=u.id_persona
      JOIN public.cfg_tipos_contacto tc ON tc.id_tipo_contacto=c.id_tipo_contacto
      WHERE u.id_usuario=p_actor AND tc.codigo='EMAIL' AND tc.activo
        AND c.principal AND c.verificado AND c.activo
        AND nullif(btrim(c.valor),'') IS NOT NULL
  ) THEN
    RAISE EXCEPTION 'MFA_REQUERIDA|Correo principal registrado no verificado.';
  END IF;
  SELECT * INTO v_cuenta FROM public.seg_fin_totp_cuentas
   WHERE id_usuario=p_actor FOR SHARE;
  IF NOT FOUND OR v_cuenta.secreto_cifrado IS NULL OR v_cuenta.habilitado_en IS NULL
     OR (v_cuenta.bloqueo_hasta IS NOT NULL AND v_cuenta.bloqueo_hasta>now()) THEN
    RAISE EXCEPTION 'MFA_REQUERIDA|El factor TOTP activo es obligatorio.';
  END IF;

  -- El puntero se bloquea: dos gerentes no pueden publicar sobre la misma versión.
  SELECT pv.* INTO v_actual
    FROM public.cfg_fin_politica_activa a
    JOIN public.cfg_fin_politicas_versiones pv ON pv.id_politica=a.id_politica
    WHERE a.id=1 FOR UPDATE OF a;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'POLITICA_NO_DISPONIBLE|Falta la política activa.';
  END IF;
  IF p_borrador ? 'idProyecto' THEN
    v_scope:=public.fn_fin_propuesta_proyecto_v2(p_version_esperada,p_borrador);
    v_normal:=v_scope->'normal'; v_anterior:=v_scope->'anterior';
    v_proyecto:=(v_normal->>'idProyecto')::bigint;
    v_codigo:='PROYECTO:'||v_proyecto::text; v_modo:=v_normal->>'modoAplicacion';
    v_version_nueva:=(v_scope->>'versionNueva')::int;
    SELECT * INTO STRICT v_actual FROM public.cfg_fin_politicas_versiones
     WHERE id_politica=(v_scope->>'idPoliticaActual')::bigint;
  ELSE
  IF v_actual.version IS DISTINCT FROM p_version_esperada THEN
    RAISE EXCEPTION 'POLITICA_CAMBIO|La versión financiera cambió. Actualice el formulario.';
  END IF;

  -- Se recalcula en PostgreSQL; no se acepta ningún hash aportado por el cliente.
  v_normal:=public.fn_fin_normalizar_borrador_v1(p_borrador);
  v_anterior:=public.fn_fin_snapshot_politica_v1(v_actual.id_politica)-ARRAY['idPolitica','codigo','version','vigenteDesde'];
  IF v_normal-'motivoPublicacion'=v_anterior THEN
    RAISE EXCEPTION 'POLITICA_SIN_CAMBIOS|No hay cambios financieros a publicar.';
  END IF;
  v_version_nueva:=v_actual.version+1;
  END IF;
  v_hash:=public.fn_fin_hash_borrador_v1(p_version_esperada,v_normal);
  SELECT * INTO v_aut
    FROM public.seg_fin_totp_autorizaciones
    WHERE id_autorizacion=p_autorizacion FOR UPDATE;
  IF NOT FOUND OR v_aut.id_usuario IS DISTINCT FROM p_actor
    OR v_aut.token_jti IS DISTINCT FROM p_jti
    OR v_aut.version_esperada IS DISTINCT FROM p_version_esperada
    OR v_aut.hash_propuesta IS DISTINCT FROM v_hash
    OR v_aut.nonce IS DISTINCT FROM p_nonce
    OR v_aut.consumido_en IS NOT NULL
    OR v_aut.expira_en<=clock_timestamp() THEN
    RAISE EXCEPTION 'AUTORIZACION_INVALIDA|TOTP vencido, reutilizado o no corresponde a esta propuesta.';
  END IF;

  UPDATE public.seg_fin_totp_autorizaciones
   SET consumido_en=clock_timestamp()
   WHERE id_autorizacion=p_autorizacion AND consumido_en IS NULL;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'AUTORIZACION_INVALIDA|El recibo ya fue consumido.';
  END IF;

  INSERT INTO public.cfg_fin_politicas_versiones(
      codigo,version,monto_separacion,modo_inicial,
      inicial_minima,inicial_maxima,inicial_fija,
      tasa_nominal_anual_pct,tasa_efectiva_anual_pct,cuotas_min,cuotas_max,dias_vencimiento_separacion,
      sistema_amortizacion,moneda,vigente_desde,id_usuario_publicador,
      motivo_publicacion,modo_aplicacion
  ) VALUES(
      v_codigo,v_version_nueva,
      (v_normal->>'montoSeparacion')::numeric,(v_normal->>'modoInicial')::varchar,
      (v_normal->>'inicialMinima')::numeric,(v_normal->>'inicialMaxima')::numeric,
      (v_normal->>'inicialFija')::numeric,
      (v_normal->>'tasaNominalAnualPct')::numeric,(v_normal->>'tasaEfectivaAnualPct')::numeric,
      (v_normal->>'cuotasMin')::integer,(v_normal->>'cuotasMax')::integer,
      (v_normal->>'diasVencimientoSeparacion')::integer,
      'FRANCES','PEN',clock_timestamp(),p_actor,v_normal->>'motivoPublicacion',v_modo
  ) RETURNING id_politica INTO v_nuevo;

  IF v_proyecto IS NULL THEN
  UPDATE public.cfg_fin_politica_activa
    SET id_politica=v_nuevo,actualizada_en=clock_timestamp()
    WHERE id=1 AND id_politica=v_actual.id_politica;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'POLITICA_CAMBIO|La política activa fue modificada.';
  END IF;

  ELSE
    INSERT INTO public.cfg_fin_politica_proyecto_activa(id_proyecto,codigo,id_politica)
    VALUES(v_proyecto,v_codigo,v_nuevo)
    ON CONFLICT(id_proyecto) DO UPDATE SET id_politica=excluded.id_politica,actualizada_en=clock_timestamp();
  END IF;
  -- Si falla auditoría o actualización: ROLLBACK de recibo, inserción y puntero.
  SELECT public.sp_registrar_auditoria(
    p_actor,'FINANCIAMIENTO'::varchar,'POLITICA_PUBLICADA'::varchar,
    'POLITICA_FINANCIERA'::varchar,v_nuevo::varchar,'EXITOSO'::varchar,
    'Publicación de nueva política financiera bajo TOTP'::varchar,
    jsonb_build_object(
      'version_anterior',v_actual.version,'id_politica_anterior',v_actual.id_politica,
      'version_nueva',v_version_nueva,'id_politica_nueva',v_nuevo,'idProyecto',v_proyecto,'modoAplicacion',v_modo,
      'hash_propuesta',v_hash,'id_autorizacion',p_autorizacion,
      'nonce',p_nonce,'jti',p_jti,'motivo',v_normal->>'motivoPublicacion',
      'parametros_anteriores',v_anterior,'parametros_nuevos',v_normal
    )
  ) INTO v_evento;
  IF v_evento IS NULL THEN
    RAISE EXCEPTION 'AUDITORIA_FALLIDA|No se registró la publicación.';
  END IF;
  RETURN jsonb_build_object(
    'idPolitica',v_nuevo,'version',v_version_nueva,
    'idPoliticaAnterior',v_actual.id_politica,
    'eventoAuditoria',v_evento,'publicado',true,
    'hashPropuesta',v_hash
  );
END;
$function$;
CREATE OR REPLACE FUNCTION public.sp_fin_previsualizar_borrador_v1(p_actor bigint, p_version integer, p_borrador jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_actual public.cfg_fin_politicas_versiones%ROWTYPE;
 v_normal jsonb;
 v_anterior jsonb;
 v_habilitado boolean;
 v_scope jsonb;
BEGIN
 IF NOT public.fn_fin_gerencia_autorizada_v1(p_actor) THEN
   RAISE EXCEPTION 'ACCESO_DENEGADO|Solo Gerencia activa puede evaluar políticas.';
 END IF;
 IF p_borrador ? 'idProyecto' THEN
   v_scope:=public.fn_fin_propuesta_proyecto_v2(p_version,p_borrador);
   SELECT habilitado INTO v_habilitado FROM public.cfg_fin_publicacion_control WHERE id=1;
   RETURN jsonb_build_object('versionActual',v_scope->'versionActual','versionNueva',v_scope->'versionNueva',
    'idPoliticaActual',v_scope->'idPoliticaActual','condiciones',v_scope->'normal',
    'hashPropuesta',public.fn_fin_hash_borrador_v1(p_version,v_scope->'normal'),
    'publicacionHabilitada',coalesce(v_habilitado,false),'mensaje','Propuesta de proyecto validada; requiere TOTP.');
 END IF;
 SELECT pv.* INTO v_actual
 FROM public.cfg_fin_politica_activa a
 JOIN public.cfg_fin_politicas_versiones pv ON pv.id_politica=a.id_politica
 WHERE a.id=1;
 IF NOT FOUND THEN
   RAISE EXCEPTION 'POLITICA_NO_DISPONIBLE|No hay versión activa.';
 END IF;
 IF p_version IS DISTINCT FROM v_actual.version THEN
   RAISE EXCEPTION 'POLITICA_CAMBIO|La versión vigente cambió. Actualice y revise su propuesta.';
 END IF;
 v_normal:=public.fn_fin_normalizar_borrador_v1(p_borrador);
 v_anterior:=public.fn_fin_snapshot_politica_v1(v_actual.id_politica)-ARRAY['idPolitica','codigo','version','vigenteDesde'];
 IF v_normal-'motivoPublicacion'=v_anterior THEN
   RAISE EXCEPTION 'POLITICA_SIN_CAMBIOS|Modifique al menos una condición antes de publicar.';
 END IF;
 SELECT habilitado INTO v_habilitado FROM public.cfg_fin_publicacion_control WHERE id=1;
 RETURN jsonb_build_object(
   'versionActual',v_actual.version,'versionNueva',v_actual.version+1,
   'idPoliticaActual',v_actual.id_politica,
   'condiciones',v_normal,
   'hashPropuesta',public.fn_fin_hash_borrador_v1(p_version,v_normal),
   'publicacionHabilitada',coalesce(v_habilitado,false),
   'mensaje',CASE WHEN coalesce(v_habilitado,false)
      THEN 'Propuesta validada: requiere nueva confirmación y TOTP.'
      ELSE 'Propuesta validada, pero la publicación está bloqueada hasta finalizar MFA y pruebas.' END
 );
END;
$function$;
CREATE OR REPLACE FUNCTION public.sp_fin_consultar_politicas_v1(p_actor bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v public.cfg_fin_politicas_versiones%ROWTYPE;
 v_historial jsonb;
BEGIN
 IF p_actor IS NULL
    OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'financing.configure'::varchar),false)
    OR NOT EXISTS(
      SELECT 1
        FROM public.seg_usuarios_roles ur
        JOIN public.seg_roles r ON r.id_rol=ur.id_rol AND r.activo
       WHERE ur.id_usuario=p_actor AND ur.activo AND ur.fecha_revocacion IS NULL
         AND r.codigo='GERENCIA'
    )
 THEN
    RAISE EXCEPTION 'ACCESO_DENEGADO|Solo Gerencia autorizada puede consultar configuraciones financieras.';
 END IF;

 SELECT pv.* INTO v
   FROM public.cfg_fin_politica_activa pa
   JOIN public.cfg_fin_politicas_versiones pv
     ON pv.id_politica=pa.id_politica AND pv.codigo=pa.codigo
  WHERE pa.id=1 AND pa.codigo='GENERAL';

 IF NOT FOUND THEN
   RAISE EXCEPTION 'POLITICA_NO_DISPONIBLE|No existe una política financiera activa.';
 END IF;

 SELECT coalesce(jsonb_agg(jsonb_build_object(
    'idPolitica',h.id_politica,'version',h.version,
    'vigenteDesde',h.vigente_desde,'publicadoEn',h.publicado_en,
    'motivo',h.motivo_publicacion,'idPublicador',h.id_usuario_publicador, 'nombrePublicador',(
 SELECT nullif(concat_ws(' ',nullif(btrim(pe.nombres),''),nullif(btrim(pe.apellido_paterno),''),nullif(btrim(pe.apellido_materno),'')),'')
 FROM public.seg_usuarios u JOIN public.core_personas pe ON pe.id_persona=u.id_persona
 WHERE u.id_usuario=h.id_usuario_publicador
 )
 ) ORDER BY h.version DESC),'[]'::jsonb) INTO v_historial
 FROM (
    SELECT id_politica,version,vigente_desde,publicado_en,motivo_publicacion,id_usuario_publicador
      FROM public.cfg_fin_politicas_versiones
     WHERE codigo='GENERAL'
     ORDER BY version DESC LIMIT 30
 ) h;

 RETURN jsonb_build_object(
   'codigo',v.codigo,
   'version',v.version,
   'idPolitica',v.id_politica,
   'vigenteDesde',v.vigente_desde,
   'montoSeparacion',v.monto_separacion,
   'modoInicial',v.modo_inicial,
   'inicialMinima',v.inicial_minima,
   'inicialMaxima',v.inicial_maxima,
   'inicialFija',v.inicial_fija,
   'tasaNominalAnualPct',CASE WHEN v.tasa_efectiva_anual_pct IS NULL THEN round(v.tasa_nominal_anual_pct,4) ELSE v.tasa_nominal_anual_pct END,
   'tasaEfectivaAnualPct',v.tasa_efectiva_anual_pct,
   'cuotasMin',v.cuotas_min,
   'cuotasMax',v.cuotas_max,
   'diasVencimientoSeparacion',v.dias_vencimiento_separacion,
   'sistemaAmortizacion',v.sistema_amortizacion,
   'moneda',v.moneda,
   'historial',v_historial,
   'publicacionHabilitada',coalesce((SELECT habilitado FROM public.cfg_fin_publicacion_control WHERE id=1),false),
   'requiereTotp',true
 );
END;
$function$;
CREATE OR REPLACE FUNCTION public.fn_fin_simular_frances_politica_v1(p_precio numeric, p_reserva numeric, p_inicial_total numeric, p_cuotas integer, p_id_politica bigint, p_fecha_firma date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 p record;
 v_capital numeric(14,2);
 v_saldo numeric(14,2);
 v_interes numeric(14,2);
 v_amortizacion numeric(14,2);
 v_importe numeric(14,2);
 v_cuota_base numeric(14,2);
 v_intereses numeric(14,2):=0;
 v_tasa numeric;
 v_potencia numeric;
 v_items jsonb:='[]'::jsonb;
 v_i integer;
BEGIN
 SELECT monto_separacion,modo_inicial,inicial_minima,inicial_maxima,inicial_fija,
        tasa_nominal_anual_pct,tasa_efectiva_anual_pct,cuotas_min,cuotas_max,version
 INTO p FROM public.cfg_fin_politicas_versiones WHERE id_politica=p_id_politica;
 IF NOT FOUND THEN RAISE EXCEPTION 'POLITICA_NO_DISPONIBLE|La política no existe.'; END IF;

 IF p_precio IS NULL OR p_precio<=0 OR p_precio<>round(p_precio,2)
    OR p_reserva IS NULL OR p_reserva<0 OR p_reserva<>round(p_reserva,2)
    OR (p_reserva<>0 AND p_reserva<>p.monto_separacion)
    OR p_inicial_total IS NULL OR p_inicial_total<>round(p_inicial_total,2)
    OR p_inicial_total>=p_precio OR p_inicial_total<p_reserva
    OR p_cuotas IS NULL OR p_cuotas NOT BETWEEN p.cuotas_min AND p.cuotas_max
    OR (p.modo_inicial='MINIMA' AND p_inicial_total<p.inicial_minima)
    OR (p.modo_inicial='RANGO' AND
        (p_inicial_total<p.inicial_minima OR p_inicial_total>p.inicial_maxima))
    OR (p.modo_inicial='FIJA' AND p_inicial_total<>p.inicial_fija)
 THEN RAISE EXCEPTION
    'FINANCIAMIENTO_INVALIDO|La inicial, número de cuotas o separación no cumple la política contractual.';
 END IF;

 v_capital:=p_precio-p_inicial_total;
 v_saldo:=v_capital;
 v_tasa:=p.tasa_nominal_anual_pct/1200;
 IF v_tasa=0 THEN
    v_cuota_base:=round(v_capital/p_cuotas,2);
 ELSE
    v_potencia:=power(1+v_tasa,p_cuotas);
    v_cuota_base:=round(v_capital*v_tasa*v_potencia/(v_potencia-1),2);
 END IF;

 FOR v_i IN 1..p_cuotas LOOP
    v_interes:=round(v_saldo*p.tasa_nominal_anual_pct/1200,2);
    IF v_i=p_cuotas THEN
       v_amortizacion:=v_saldo;
       v_importe:=v_amortizacion+v_interes;
    ELSE
       v_importe:=v_cuota_base;
       v_amortizacion:=v_importe-v_interes;
    END IF;
    IF v_amortizacion<=0 OR v_amortizacion>v_saldo OR v_importe<=0
    THEN RAISE EXCEPTION 'PLAN_INCONSISTENTE|La cuota no amortiza el saldo.'; END IF;
    v_saldo:=round(v_saldo-v_amortizacion,2);
    v_intereses:=v_intereses+v_interes;
    v_items:=v_items||jsonb_build_array(jsonb_build_object(
       'numero',v_i,'capital',v_amortizacion,'interes',v_interes,
       'cuota',v_importe,'saldo',v_saldo,
       'fechaVencimiento', CASE WHEN p_fecha_firma IS NULL THEN NULL
          ELSE (p_fecha_firma+make_interval(months=>v_i))::date END
    ));
 END LOOP;
 IF v_saldo<>0 THEN RAISE EXCEPTION 'PLAN_INCONSISTENTE|El saldo final es distinto de cero.'; END IF;

 RETURN jsonb_build_object(
  'sistema','FRANCES','version','FRANCES_POLITICA_V'||p.version,
  'idPolitica',p_id_politica,'politicaVersion',p.version,
  'tasaAnualPct',CASE WHEN p.tasa_efectiva_anual_pct IS NULL THEN round(p.tasa_nominal_anual_pct,4) ELSE p.tasa_nominal_anual_pct END,
  'tasaMensualPct',CASE WHEN p.tasa_efectiva_anual_pct IS NULL THEN round(p.tasa_nominal_anual_pct,4)/12 ELSE p.tasa_nominal_anual_pct/12 END,
  'inicialTotal',p_inicial_total,
  'reservaAplicada',p_reserva,
  'inicialAdicional',p_inicial_total-p_reserva,
  'cuotaMensual',v_cuota_base,'capitalFinanciado',v_capital,
  'interesTotal',v_intereses,
  'totalCuotas',v_capital+v_intereses,
  'totalOperacion',p_precio+v_intereses,
  'fechaPrimeraCuota',CASE WHEN p_fecha_firma IS NULL THEN NULL
     ELSE (p_fecha_firma+interval '1 month')::date END,
  'cuotas',v_items)||CASE WHEN p.tasa_efectiva_anual_pct IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('tipoTasaContractual','TEA','tasaEfectivaAnualPct',p.tasa_efectiva_anual_pct) END;
END;
$function$;
CREATE OR REPLACE FUNCTION public.sp_portal_cliente_cronograma_v1(p_actor bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
  v_resumen jsonb;
  v_operacion jsonb;
  v_items jsonb := '[]'::jsonb;
  v_cuotas jsonb;
  v_movimientos jsonb;
  v_estados jsonb;
  v_plan bigint;
  v_fin jsonb;
  v_reserva_confirmada numeric;
  v_plan_estado text;
  v_venta bigint;
  v_fecha_corte date := (now() AT TIME ZONE 'America/Lima')::date;
BEGIN
  -- Valida identidad, rol CLIENTE activo, cuenta habilitada y titularidad.
  -- Reutiliza la selección del plan activo y contrato vigente firmado.
  v_resumen := public.sp_portal_cliente_resumen_v1(p_actor);

  FOR v_operacion IN
    SELECT DISTINCT ON ((x.value->>'id_venta')::bigint) x.value
    FROM jsonb_array_elements(v_resumen->'operaciones') AS x(value)
    ORDER BY (x.value->>'id_venta')::bigint
  LOOP
    v_venta := (v_operacion->>'id_venta')::bigint;
    v_fin := v_operacion->'financiamiento';
    v_plan := (v_fin->>'idPlanPago')::bigint;
    v_plan_estado := NULL;
    v_reserva_confirmada := NULL;

    -- Mantener historial de un plan completado sin hacerlo elegible para nuevos cobros.
    -- Solo la última versión, de una venta propia formalizada con contrato firmado.
    IF v_plan IS NULL AND v_operacion->>'modalidad'<>'CONTADO'
      AND v_operacion->>'estado_venta' IN ('CONTRATADA','COMPLETADA','CONFIRMADA') THEN
      SELECT pp.id_plan_pago,jsonb_build_object(
        'idPlanPago',pp.id_plan_pago,'codigoPlan',pp.codigo,'numeroCuotas',pp.numero_cuotas,
        'cuotasPagadas',coalesce(cu.pagadas,0),'montoVenta',pp.monto_venta,
        'inicialAdicionalPactada',pp.monto_inicial,'reservaAcreditada',pp.monto_reserva_aplicada,
        'capitalFinanciado',pp.capital_financiado,'interesTotalPactado',pp.monto_interes_total,
        'tasaInteresMensualPct',pp.tasa_interes_pct,'totalCuotasPactado',pp.monto_total_financiado,
        'saldoInicial',greatest(0,pp.monto_inicial-coalesce(ini.aplicado,0)),
        'saldoCuotas',coalesce(cu.saldo,0),'totalAplicadoCuotas',coalesce(cu.aplicado,0),
        'saldoTotal',greatest(0,pp.monto_inicial-coalesce(ini.aplicado,0))+coalesce(cu.saldo,0),
        'proximaCuota',NULL)
      INTO v_plan,v_fin
      FROM public.pag_planes_pago pp
      JOIN public.cfg_estados_plan_pago ep USING(id_estado_plan_pago)
      LEFT JOIN LATERAL (
        SELECT count(*) FILTER(WHERE z.saldo=0)::integer pagadas,coalesce(sum(z.saldo),0) saldo,
          coalesce(sum(z.monto_cuota-z.saldo),0) aplicado
        FROM (SELECT q.monto_cuota,public.fn_fin_saldo_cuota_confirmado_v1(q.id_cuota) saldo
          FROM public.pag_cuotas q JOIN public.cfg_estados_cuota eq USING(id_estado_cuota)
          WHERE q.id_plan_pago=pp.id_plan_pago AND eq.codigo<>'SUSTITUIDA') z
      ) cu ON true
      LEFT JOIN LATERAL (
        SELECT sum(a.monto_aplicado) aplicado FROM public.pag_aplicaciones_pago a
        JOIN public.cfg_tipos_aplicacion_pago ta ON ta.id_tipo_aplicacion_pago=a.id_tipo_aplicacion_pago AND ta.codigo='INICIAL'
        JOIN public.pag_pagos p ON p.id_pago=a.id_pago AND p.id_plan_pago=a.id_plan_pago
        JOIN public.cfg_estados_pago e ON e.id_estado_pago=p.id_estado_pago AND e.codigo='CONFIRMADO'
        WHERE (a.id_plan_pago=pp.id_plan_pago OR (pp.capital_apertura_prepago IS NOT NULL AND p.id_venta=v_venta
          AND EXISTS(SELECT 1 FROM public.pag_planes_pago h WHERE h.id_plan_pago=a.id_plan_pago AND h.id_venta=v_venta)))
          AND a.id_cuota IS NULL AND a.activo
      ) ini ON true
      WHERE pp.id_venta=v_venta AND ep.codigo='COMPLETADO'
        AND (pp.es_vigente OR (NOT EXISTS(SELECT 1 FROM public.pag_planes_pago h WHERE h.id_venta=v_venta AND h.es_vigente)
          AND pp.id_plan_pago=(SELECT x.id_plan_pago FROM public.pag_planes_pago x
          WHERE x.id_venta=v_venta ORDER BY x.numero_version DESC,x.id_plan_pago DESC LIMIT 1)))
        AND EXISTS(SELECT 1 FROM public.ven_contratos ct JOIN public.cfg_estados_contrato ec USING(id_estado_contrato)
          WHERE ct.id_venta=v_venta AND ct.fecha_firma IS NOT NULL AND ec.codigo='VIGENTE');
    END IF;
    v_cuotas := '[]'::jsonb;
    v_movimientos := '[]'::jsonb;
    v_estados := jsonb_build_object(
      'cantidad',0,'pendientes',0,'parciales',0,'vencidas',0,
      'pagadas',0,'anuladas',0,'atrasadas',0,'proximas7Dias',0,
      'montoAtrasado',0,'montoProximo',0,'discrepanciasRegistro',0
    );

    IF v_plan IS NOT NULL THEN
      -- Defensa adicional: jamás utilizar un plan desvinculado de la venta
      -- previamente autorizada por el procedimiento privado del Portal.
      IF NOT EXISTS (
        SELECT 1 FROM public.pag_planes_pago pp
        JOIN public.cfg_estados_plan_pago ep
          ON ep.id_estado_plan_pago=pp.id_estado_plan_pago
          AND ep.codigo IN ('ACTIVO','COMPLETADO')
        WHERE pp.id_plan_pago=v_plan AND pp.id_venta=v_venta
          AND ( (ep.codigo='ACTIVO' AND pp.es_vigente) OR (ep.codigo='COMPLETADO' AND (pp.es_vigente OR (NOT EXISTS(SELECT 1 FROM public.pag_planes_pago h WHERE h.id_venta=v_venta AND h.es_vigente) AND pp.id_plan_pago=(SELECT x.id_plan_pago FROM public.pag_planes_pago x WHERE x.id_venta=v_venta ORDER BY x.numero_version DESC,x.id_plan_pago DESC LIMIT 1)))) )
          AND EXISTS (
            SELECT 1 FROM public.ven_contratos ct
            JOIN public.cfg_estados_contrato ec
              ON ec.id_estado_contrato=ct.id_estado_contrato
              AND ec.codigo='VIGENTE'
            WHERE ct.id_venta=v_venta AND ct.fecha_firma IS NOT NULL
          )
      ) THEN
        RAISE EXCEPTION 'PORTAL_PLAN_NO_AUTORIZADO|Plan inconsistente.';
      END IF;

      SELECT ep.codigo,least(pp.monto_reserva_aplicada,greatest(0,
        CASE WHEN v.id_reserva IS NULL THEN 0 ELSE public.fn_sep_credito_venta_confirmado_v1(v.id_venta,v.id_reserva) END))
      INTO v_plan_estado,v_reserva_confirmada
      FROM public.pag_planes_pago pp JOIN public.cfg_estados_plan_pago ep USING(id_estado_plan_pago)
      JOIN public.ven_ventas v USING(id_venta) WHERE pp.id_plan_pago=v_plan AND v.id_venta=v_venta;

      WITH cuotas_base AS (
        SELECT c.id_cuota,c.numero_cuota,c.fecha_vencimiento,
          c.monto_capital,c.monto_interes,c.monto_cuota,
          ec.codigo AS estado_registrado,
          public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota) AS saldo
        FROM public.pag_cuotas c
        JOIN public.cfg_estados_cuota ec
          ON ec.id_estado_cuota=c.id_estado_cuota
        WHERE c.id_plan_pago=v_plan
      ),
      clasificadas AS (
        SELECT b.*,
          public.fn_crm_clasificar_cuota_v1(
            b.estado_registrado,b.monto_cuota,
            b.monto_cuota-b.saldo,b.fecha_vencimiento,v_fecha_corte
          ) AS estado
        FROM cuotas_base b
      ), revision AS (
        SELECT c.*,coalesce(rv.monto,0) monto_revision,coalesce(rv.a_tiempo,0)>=c.saldo AND c.saldo>0 AS protegido
        FROM clasificadas c LEFT JOIN LATERAL (SELECT max(d.monto) monto,max(d.monto) FILTER(WHERE d.fecha_recepcion<=c.fecha_vencimiento AND d.fecha_operacion<=c.fecha_vencimiento) a_tiempo FROM sgi_finanzas_privado.fn_fin_cuotas_revision_v1(v_plan) d WHERE d.id_cuota=c.id_cuota) rv ON true
      )
      SELECT
        coalesce(jsonb_agg(jsonb_build_object(
          'idCuota',c.id_cuota,'numero',c.numero_cuota,
          'fechaVencimiento',to_char(c.fecha_vencimiento,'YYYY-MM-DD'),
          'capital',c.monto_capital,'interes',c.monto_interes,
          'montoCuota',c.monto_cuota,
          'abonadoConfirmado',c.monto_cuota-c.saldo,
          'saldoCuota',(c.estado->>'saldoCuota')::numeric,
          'estadoCalculado',c.estado->>'estadoCalculado',
          'enRevision',c.saldo>0 AND c.monto_revision>0 AND c.estado->>'estadoCalculado' NOT IN ('ANULADA','SUSTITUIDA'),
          'montoEnRevision',least(greatest(c.saldo,0),c.monto_revision),
          'revisionATiempo',c.protegido,
          'estadoRegistrado',c.estado->>'estadoRegistrado',
          'estadoDifiereRegistro',(c.estado->>'estadoDifiereRegistro')::boolean,
          'cuotaAtrasada',((c.estado->>'cuotaAtrasada')::boolean AND NOT c.protegido),
          'diasMora',CASE WHEN c.protegido THEN 0 ELSE (c.estado->>'diasMora')::integer END,
          'proxima7Dias',((c.estado->>'proxima7Dias')::boolean AND NOT c.protegido)
        ) ORDER BY c.numero_cuota,c.id_cuota),'[]'::jsonb),
        jsonb_build_object(
          'cantidad',count(*)::integer,
          'enRevision',count(*) FILTER(WHERE c.saldo>0 AND c.monto_revision>0 AND c.estado->>'estadoCalculado' NOT IN ('ANULADA','SUSTITUIDA'))::integer,
          'pendientes',count(*) FILTER (WHERE c.estado->>'estado'='PENDIENTE')::integer,
          'parciales',count(*) FILTER (WHERE c.estado->>'estado'='PARCIAL')::integer,
          'vencidas',count(*) FILTER (WHERE c.estado->>'estado'='VENCIDA')::integer,
          'pagadas',count(*) FILTER (WHERE c.estado->>'estado'='PAGADA')::integer,
          'anuladas',count(*) FILTER (WHERE c.estado->>'estado'='ANULADA')::integer,
          'atrasadas',count(*) FILTER (WHERE ((c.estado->>'cuotaAtrasada')::boolean AND NOT c.protegido))::integer,
          'proximas7Dias',count(*) FILTER (WHERE ((c.estado->>'proxima7Dias')::boolean AND NOT c.protegido))::integer,
          'montoAtrasado',coalesce(sum(c.saldo) FILTER (
            WHERE ((c.estado->>'cuotaAtrasada')::boolean AND NOT c.protegido)),0),
          'montoProximo',coalesce(sum(c.saldo) FILTER (
            WHERE ((c.estado->>'proxima7Dias')::boolean AND NOT c.protegido)),0),
          'discrepanciasRegistro',count(*) FILTER (
            WHERE (c.estado->>'estadoDifiereRegistro')::boolean)::integer
        )
      INTO v_cuotas,v_estados
      FROM revision c;

      -- Movimientos: únicamente la porción de pagos CONFIRMADOS que fue
      -- efectivamente aplicada; no el importe completo del voucher.
      -- No se devuelven rutas de Storage, hash ni archivos internos.
      SELECT coalesce(jsonb_agg(jsonb_build_object(
        'idAplicacion',a.id_aplicacion_pago,
        'codigoPago',sgi_finanzas_privado.fn_codigo_fin_v1('PAG',CASE ta.codigo WHEN 'INICIAL' THEN 'INI' WHEN 'CUOTA' THEN 'CUO' ELSE 'OTR' END,p.id_pago,p.fecha_creacion),
        'tipo',ta.codigo,
        'numeroCuota',c.numero_cuota,
        'fechaOperacion',to_char(p.fecha_operacion AT TIME ZONE 'America/Lima','YYYY-MM-DD'),
        'fechaAplicacion',to_char(a.fecha_aplicacion AT TIME ZONE 'America/Lima','YYYY-MM-DD'),
        'montoAplicado',a.monto_aplicado
      ) ORDER BY a.fecha_aplicacion DESC,a.id_aplicacion_pago DESC),'[]'::jsonb)
      INTO v_movimientos
      FROM public.pag_aplicaciones_pago a
      JOIN public.pag_pagos p
        ON p.id_pago=a.id_pago AND p.id_plan_pago=a.id_plan_pago
        AND (p.id_venta=v_venta OR p.id_venta IS NULL)
      JOIN public.cfg_estados_pago ep
        ON ep.id_estado_pago=p.id_estado_pago AND ep.codigo='CONFIRMADO'
      JOIN public.cfg_tipos_aplicacion_pago ta
        ON ta.id_tipo_aplicacion_pago=a.id_tipo_aplicacion_pago
        AND ta.codigo IN ('CUOTA','INICIAL','AMORTIZACION_CAPITAL','INTERES_DEVENGADO')
      LEFT JOIN public.pag_cuotas c
        ON c.id_cuota=a.id_cuota AND c.id_plan_pago=a.id_plan_pago
      WHERE (a.id_plan_pago=v_plan OR (p.id_venta=v_venta
          AND EXISTS(SELECT 1 FROM public.pag_planes_pago h WHERE h.id_plan_pago=a.id_plan_pago AND h.id_venta=v_venta)
          AND EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_ejecuciones_prepago_v1 ex
             WHERE ex.id_plan_nuevo=v_plan OR ex.id_plan_anterior=v_plan)))
        AND a.activo
        AND ((ta.codigo IN ('INICIAL','AMORTIZACION_CAPITAL','INTERES_DEVENGADO') AND a.id_cuota IS NULL)
          OR (ta.codigo='CUOTA' AND c.id_cuota IS NOT NULL));
      IF EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_ejecuciones_prepago_v1 ex
          WHERE ex.id_plan_nuevo=v_plan OR ex.id_plan_anterior=v_plan) THEN
        v_fin:=v_fin||jsonb_build_object('prepago',sgi_finanzas_privado.fn_prepago_resumen_versionado_v1(v_venta)-'cuotas');
      END IF;
    END IF;

    IF v_plan IS NOT NULL AND v_fin IS NOT NULL THEN
      SELECT v_fin||jsonb_build_object(
        'tipoTasaContractual',CASE WHEN jsonb_typeof(pp.politica_financiera_snapshot->'tasaEfectivaAnualPct')='number' THEN 'TEA'
          WHEN jsonb_typeof(pp.politica_financiera_snapshot->'tasaNominalAnualPct')='number' THEN 'TNA' ELSE 'NO_VERIFICADA' END,
        'tasaEfectivaAnualPct',CASE WHEN jsonb_typeof(pp.politica_financiera_snapshot->'tasaEfectivaAnualPct')='number' THEN (pp.politica_financiera_snapshot->>'tasaEfectivaAnualPct')::numeric
          WHEN jsonb_typeof(pp.politica_financiera_snapshot->'tasaNominalAnualPct')='number' THEN round((power(1+(pp.politica_financiera_snapshot->>'tasaNominalAnualPct')::numeric/1200,12)-1)*100,12)
          ELSE round((power(1+pp.tasa_interes_pct/100,12)-1)*100,12) END)
      INTO v_fin FROM public.pag_planes_pago pp WHERE pp.id_plan_pago=v_plan AND pp.id_venta=v_venta;
    END IF;

    v_items := v_items || jsonb_build_array(jsonb_build_object(
      'idVenta',v_venta,
      'codigoVenta',v_operacion->>'codigo_venta',
      'proyecto',v_operacion->>'proyecto',
      'manzana',v_operacion->>'manzana',
      'numeroLote',v_operacion->>'numero_lote',
      'modalidad',v_operacion->>'modalidad',
      'estadoVenta',v_operacion->>'estado_venta',
      'precioVenta',v_operacion->'precio_venta',
      'montoContadoAcreditado',v_operacion->'monto_contado_acreditado',
      'pagoContadoCompleto',v_operacion->'pago_contado_completo',
      'estadoPlan',v_plan_estado,
      'reservaConfirmada',v_reserva_confirmada,
      'financiamiento',v_fin,
      'cuotas',v_cuotas,
      'resumenEstados',v_estados,
      'movimientosConfirmados',v_movimientos
    ));
  END LOOP;

  RETURN jsonb_build_object(
    'items',v_items,'total',jsonb_array_length(v_items),
    'moneda','PEN','fechaCorte',to_char(v_fecha_corte,'YYYY-MM-DD'),
    'fuente','APLICACIONES_CONFIRMADAS',
    'advertenciaInicial','El saldo de inicial adicional sin aplicación confirmada es un importe por conciliar, no una mora automática.',
    'advertenciaPagos','Los vouchers pendientes, rechazados o pagos no aplicados no reducen los saldos.'
  );
END;
$function$;
COMMIT;
