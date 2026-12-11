-- Presencia oficial automática solamente al registrar una nueva salida compatible.
-- No reclasifica faltas, no calcula descuentos y no modifica registros históricos.
BEGIN;
ALTER TABLE sgi_asesores_privado.asistencias ALTER COLUMN actor DROP NOT NULL;
ALTER TABLE sgi_asesores_privado.asistencias
 ADD CONSTRAINT asistencia_actor_sistema CHECK (actor IS NOT NULL OR (estado='PRESENTE' AND version=1));
ALTER TABLE sgi_asesores_privado.asistencia_eventos ALTER COLUMN actor DROP NOT NULL;
ALTER TABLE sgi_asesores_privado.asistencia_eventos
 ADD CONSTRAINT asistencia_evento_actor_sistema CHECK ((actor IS NULL)=(evento='REGISTRO_AUTOMATICO'));
ALTER TABLE sgi_asesores_privado.marcaciones_validaciones ALTER COLUMN actor DROP NOT NULL;
ALTER TABLE sgi_asesores_privado.marcaciones_validaciones
 ADD COLUMN origen text GENERATED ALWAYS AS (CASE WHEN actor IS NULL THEN 'SISTEMA' ELSE 'ADMINISTRATIVO' END) STORED;

-- Solo el RPC de marcación validado, ejecutado con su propietario, puede invocar este núcleo.
-- p_instante es la misma hora servidor usada para guardar la salida; no procede del cliente.
CREATE FUNCTION sgi_asesores_privado.validar_presencia_automatica(p_salida bigint,p_instante timestamptz)
RETURNS bigint LANGUAGE plpgsql SET search_path TO 'pg_catalog','pg_temp' AS $$
DECLARE
 ent sgi_asesores_privado.marcaciones_asistencia%ROWTYPE;
 sal sgi_asesores_privado.marcaciones_asistencia%ROWTYPE;
 c sgi_asesores_privado.condiciones_laborales%ROWTYPE;
 j sgi_asesores_privado.jornadas%ROWTYPE;
 p sgi_asesores_privado.politicas_incidencias%ROWTYPE;
 a sgi_asesores_privado.asistencias%ROWTYPE;
 w public.rrhh_trabajadores%ROWTYPE;
 dia integer; asesor bigint; cantidad integer; tarde integer; antes integer;
BEGIN
 SELECT * INTO sal FROM sgi_asesores_privado.marcaciones_asistencia WHERE id=p_salida AND tipo='SALIDA';
 IF NOT FOUND OR p_instante IS DISTINCT FROM sal.hora THEN RETURN NULL; END IF;
 SELECT * INTO w FROM public.rrhh_trabajadores WHERE id_trabajador=sal.id_trabajador FOR UPDATE;
 IF NOT FOUND OR w.fecha_ingreso>sal.fecha OR (w.fecha_cese IS NOT NULL AND w.fecha_cese<sal.fecha)
  OR NOT rrhh_contratos_privado.vigente(w.id_trabajador,sal.fecha) THEN RETURN NULL; END IF;
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.asistencias WHERE id_trabajador=w.id_trabajador AND fecha=sal.fecha)
  OR EXISTS(SELECT 1 FROM sgi_asesores_privado.incidencias_laborales WHERE id_trabajador=w.id_trabajador AND fecha=sal.fecha)
  OR EXISTS(SELECT 1 FROM public.rrhh_suspensiones_laborales s WHERE s.id_trabajador=w.id_trabajador
   AND s.fecha_aplicacion IS NOT NULL AND s.fecha_cancelacion IS NULL
   AND (s.fecha_inicio AT TIME ZONE 'America/Lima')::date<=sal.fecha AND (s.fecha_fin AT TIME ZONE 'America/Lima')::date>=sal.fecha) THEN RETURN NULL; END IF;
 SELECT * INTO ent FROM sgi_asesores_privado.marcaciones_asistencia WHERE id_trabajador=w.id_trabajador AND fecha=sal.fecha AND tipo='ENTRADA';
 IF NOT FOUND OR ent.hora>=sal.hora OR ent.id_jornada IS DISTINCT FROM sal.id_jornada
  OR ent.id_condicion IS DISTINCT FROM sal.id_condicion OR ent.id_asesor IS DISTINCT FROM sal.id_asesor
  OR ent.qr_huella=sal.qr_huella OR ent.actor IS DISTINCT FROM sal.actor
  OR NOT EXISTS(SELECT 1 FROM public.seg_usuarios u WHERE u.id_usuario=sal.actor AND u.id_persona=w.id_persona)
  THEN RETURN NULL; END IF;
 SELECT * INTO c FROM sgi_asesores_privado.condiciones_laborales WHERE id_trabajador=w.id_trabajador AND desde<=sal.fecha ORDER BY desde DESC LIMIT 1;
 SELECT * INTO j FROM sgi_asesores_privado.jornadas WHERE id_trabajador=w.id_trabajador AND desde<=sal.fecha ORDER BY desde DESC LIMIT 1;
 SELECT * INTO p FROM sgi_asesores_privado.politicas_incidencias WHERE desde<=sal.fecha ORDER BY desde DESC LIMIT 1;
 dia:=extract(isodow FROM sal.fecha)::integer;
 IF c.id_condicion IS NULL OR c.id_horario IS NULL OR c.sueldo_mensual<=0 OR j.id_jornada IS NULL
  OR j.id_condicion IS DISTINCT FROM c.id_condicion OR j.id_jornada IS DISTINCT FROM sal.id_jornada
  OR c.id_condicion IS DISTINCT FROM sal.id_condicion OR c.id_asesor IS DISTINCT FROM sal.id_asesor
  OR coalesce(j.minutos[dia],0)<=0 OR j.entradas[dia] IS NULL OR j.salidas[dia] IS NULL OR p.id IS NULL THEN RETURN NULL; END IF;
 tarde:=greatest(0,floor(extract(epoch FROM ((ent.hora AT TIME ZONE 'America/Lima')-(sal.fecha::timestamp+j.entradas[dia]*interval '1 minute')))/60)::integer);
 antes:=greatest(0,floor(extract(epoch FROM ((sal.fecha::timestamp+j.salidas[dia]*interval '1 minute')-(sal.hora AT TIME ZONE 'America/Lima')))/60)::integer);
 -- Incidencias económicas o salidas anticipadas no se aprueban automáticamente.
 IF tarde>p.tolerancia OR antes>0 THEN RETURN NULL; END IF;
 SELECT count(*),min(id_asesor) INTO cantidad,asesor FROM public.com_asesores WHERE id_persona=w.id_persona;
 IF cantidad>1 THEN RETURN NULL; END IF;
 IF asesor IS NOT NULL THEN PERFORM 1 FROM public.com_asesores WHERE id_asesor=asesor FOR UPDATE; END IF;
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidaciones l WHERE (l.id_trabajador=w.id_trabajador OR l.id_asesor=asesor)
  AND sal.fecha BETWEEN l.periodo AND l.hasta AND (l.estado IN ('PAGADA','LIQUIDADA_SIN_PAGO')
  OR EXISTS(SELECT 1 FROM sgi_asesores_privado.fin_operaciones o WHERE o.tipo='LIQUIDACION' AND o.origen=l.id_liquidacion AND o.estado<>'RECHAZADO'))) THEN RETURN NULL; END IF;
 -- Evidencia histórica de QR emitido y válido al marcar, más margen GPS ya comprobado por el RPC.
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.marcaciones_asistencia m WHERE m.id IN (ent.id,sal.id)
  AND (m.id_terminal IS NULL OR m.precision_m<=0 OR m.distancia<0 OR m.distancia+m.precision_m>m.radio+0.01
   OR NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.qr_asistencia q WHERE q.huella=m.qr_huella
     AND q.id_terminal=m.id_terminal AND q.id_sede=m.id_sede AND q.emitido<=m.hora AND q.vence>m.hora)
   OR NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.sedes_asistencia s WHERE s.id=m.id_sede AND s.activa)
   OR NOT coalesce(sgi_asesores_privado.sede_trabajador_permitida(w.id_trabajador,asesor,m.id_sede),false))) THEN RETURN NULL; END IF;
 INSERT INTO sgi_asesores_privado.asistencias(id_asesor,id_trabajador,id_jornada,id_condicion,fecha,minutos_programados,sueldo_base,id_moneda,divisor_dias,estado,motivo,actor)
 VALUES(c.id_asesor,w.id_trabajador,j.id_jornada,c.id_condicion,sal.fecha,j.minutos[dia],c.sueldo_mensual,c.id_moneda,j.divisor_dias,
  'PRESENTE','Validación automática QR/GPS de entrada #'||ent.id||' y salida #'||sal.id,NULL) RETURNING * INTO a;
 INSERT INTO sgi_asesores_privado.asistencia_eventos(id_asistencia,version,evento,datos,actor)
 VALUES(a.id_asistencia,a.version,'REGISTRO_AUTOMATICO',to_jsonb(a)||jsonb_build_object('origen','SISTEMA','entrada',ent.id,'salida',sal.id,'politica',p.id),NULL);
 INSERT INTO sgi_asesores_privado.marcaciones_validaciones(id_asistencia,entrada,salida,actor)
 VALUES(a.id_asistencia,ent.id,sal.id,NULL);
 RETURN a.id_asistencia;
END $$;
REVOKE ALL ON FUNCTION sgi_asesores_privado.validar_presencia_automatica(bigint,timestamptz) FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;

-- Conservar contrato del RPC, sus permisos y las validaciones previas.
DO $patch$
DECLARE d text; ancla constant text := 'RETURN jsonb_build_object(''id'',mid,''hora'',ahora,''tipo'',p_tipo,''sede'',s.nombre);';
BEGIN
 d:=pg_get_functiondef('public.sp_asesores_marcar_v1(bigint,text,text,numeric,numeric,numeric)'::regprocedure);
 IF strpos(d,ancla)=0 THEN RAISE EXCEPTION 'RRHH_AUTO_MARCAR_ANCLA'; END IF;
 EXECUTE replace(d,ancla,'IF p_tipo=''SALIDA'' THEN PERFORM sgi_asesores_privado.validar_presencia_automatica(mid,ahora); END IF; '||ancla);
END $patch$;

-- Etiquetar solo los actores del registro oficial/evento/validación; no reinterpretar otros NULL históricos.
DO $patch$
DECLARE f regprocedure; d text; alias_actor text;
BEGIN
 FOR f IN SELECT unnest(ARRAY[to_regprocedure('public.sp_rrhh_asistencia_listar_v1(bigint,date,date)'),to_regprocedure('public.sp_asesores_asistencia_listar_v1(bigint,date,date)')]) LOOP
  IF f IS NULL THEN CONTINUE; END IF; -- La suite aislada no carga el consumidor legado.
  d:=pg_get_functiondef(f);
  FOREACH alias_actor IN ARRAY ARRAY['a','e','v'] LOOP
   d:=replace(d,'sgi_asesores_privado.nombre_actor('||alias_actor||'.actor)',
    'CASE WHEN '||alias_actor||'.actor IS NULL THEN ''Sistema (automático)'' ELSE sgi_asesores_privado.nombre_actor('||alias_actor||'.actor) END');
  END LOOP;
  EXECUTE d;
 END LOOP;
END $patch$;
COMMIT;
