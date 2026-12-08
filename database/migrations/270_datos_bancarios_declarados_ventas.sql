-- 270: captura original de fecha y cuenta, subsanación comercial y conciliación inmutable.
BEGIN;
ALTER TABLE public.ven_ventas_medios_pago ADD COLUMN IF NOT EXISTS fecha_operacion_declarada date;
ALTER TABLE sgi_finanzas_privado.venta_subsanaciones_comerciales_v1 ADD COLUMN IF NOT EXISTS id_cuenta_declarada bigint REFERENCES public.fin_cuentas_financieras(id_cuenta_financiera), ADD COLUMN IF NOT EXISTS fecha_operacion_declarada date, ADD COLUMN IF NOT EXISTS datos_bancarios_anteriores jsonb;
CREATE OR REPLACE FUNCTION public.sp_crm_registrar_venta_pendiente_v14(p_actor bigint, p_prospecto bigint, p_lote bigint, p_modalidad character varying, p_monto_total numeric, p_monto_inicial numeric, p_numero_cuotas integer, p_tasa_mensual_pct numeric, p_observaciones text, p_datos jsonb, p_pago jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_id_politica_esperada bigint;
 v_persona bigint; v_origen integer; v_doc_tipo integer; v_asignado bigint; v_nuevo_asesor bigint;
 v_nombre text; v_paterno text; v_materno text; v_email text; v_telefono text;
 v_doc text; v_tipo text; v_direccion text; v_motivo text; v_mensaje text;
 v_proyecto bigint; v_contacto_id bigint; v_doc_id bigint; v_dir_id bigint;
 v_valor text; v_verificado boolean; v_actual_tipo integer;
 v_cantidad_documentos integer;
 v_resultado jsonb; v_tipo_contacto integer;
 v_metodo text; v_id_metodo integer; v_requiere_numero boolean;
 v_numero_operacion text; v_archivos jsonb; v_archivo jsonb;
 v_key text; v_nombre_archivo text; v_mime text; v_size bigint;
 v_archivos_vistos text[]:='{}'::text[];
 v_cantidad integer; v_id_venta bigint; v_monto_objetivo numeric;
 v_estado_civil text; v_conyuge jsonb;
 v_conyuge_nombres text; v_conyuge_paterno text;
 v_conyuge_materno text; v_conyuge_telefono text;
 v_conyuge_correo text; v_conyuge_tipo text;
 v_conyuge_documento text;
 v_referencia text; v_pais text; v_departamento text;
 v_provincia text; v_distrito text;
 v_id_pais bigint; v_id_departamento bigint; v_id_provincia bigint; v_id_distrito bigint;
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.create'::varchar),false)
    OR NOT coalesce(public.fn_crm_puede_consultar_prospecto(p_actor,p_prospecto),false)
 THEN RAISE EXCEPTION 'DENEGADO|No puede registrar esta venta.'; END IF;
 IF p_pago IS NULL OR jsonb_typeof(p_pago)<>'object' THEN
   RAISE EXCEPTION 'PAGO_INVALIDO|Seleccione método de pago y adjunte los comprobantes necesarios.';
 END IF;
 v_metodo:=upper(trim(coalesce(p_pago->>'metodoPago','')));
 SELECT id_metodo_pago,requiere_numero_operacion
  INTO v_id_metodo,v_requiere_numero
 FROM public.cfg_metodos_pago WHERE codigo=v_metodo AND activo;
 IF v_id_metodo IS NULL THEN
   RAISE EXCEPTION 'METODO_PAGO_INVALIDO|Seleccione un método de pago activo.';
 END IF;
 v_numero_operacion:=trim(coalesce(p_pago->>'numeroOperacion',''));
 IF length(v_numero_operacion)>80 OR
    (v_requiere_numero AND v_numero_operacion='')
 THEN RAISE EXCEPTION 'OPERACION_REQUERIDA|Indique el número de operación del pago.';
 END IF;
 v_archivos:=p_pago->'comprobantes';
 IF v_archivos IS NULL OR jsonb_typeof(v_archivos)<>'array'
 THEN RAISE EXCEPTION 'ARCHIVOS_INVALIDOS|Se esperaba lista de comprobantes.';
 END IF;
 v_cantidad:=jsonb_array_length(v_archivos);
 IF v_cantidad>8 OR (v_metodo<>'EFECTIVO' AND v_cantidad=0)
 THEN RAISE EXCEPTION 'VOUCHER_REQUERIDO|Adjunte de 1 a 8 comprobantes, excepto si paga en efectivo.';
 END IF;
 FOR v_archivo IN SELECT value FROM jsonb_array_elements(v_archivos) LOOP
   v_key:=coalesce(v_archivo->>'claveArchivo','');
   v_nombre_archivo:=coalesce(v_archivo->>'nombreArchivo','');
   v_mime:=coalesce(v_archivo->>'tipoMime','');
   IF coalesce(v_archivo->>'tamanioBytes','') !~ '^[0-9]+$' THEN
     RAISE EXCEPTION 'ARCHIVO_INVALIDO|Tamaño de comprobante inválido.';
   END IF;
   v_size:=(v_archivo->>'tamanioBytes')::bigint;
   IF v_key !~ ('^ventas/p-'||p_prospecto::text||'/l-'||
       p_lote::text||'/[a-f0-9-]{36}\.(pdf|jpg|png|webp)$')
      OR v_nombre_archivo='' OR length(v_nombre_archivo)>255
      OR v_mime NOT IN('application/pdf','image/jpeg','image/png','image/webp')
      OR v_size<1 OR v_size>5242880 OR v_key=ANY(v_archivos_vistos)
      OR EXISTS(SELECT 1 FROM public.ven_ventas_comprobantes WHERE clave_archivo=v_key)
   THEN RAISE EXCEPTION 'ARCHIVO_INVALIDO|Referencia de comprobante inválida o duplicada.';
   END IF;
   IF NOT EXISTS (
      SELECT 1 FROM storage.objects obj WHERE obj.bucket_id='vouchers-ventas-private'
       AND obj.name=v_key AND obj.metadata->>'mimetype'=v_mime
       AND (obj.metadata->>'size') ~ '^[0-9]+$'
       AND (obj.metadata->>'size')::bigint=v_size
   ) THEN RAISE EXCEPTION 'VOUCHER_NO_CARGADO|Archivo no encontrado o distinto del enviado.';
   END IF;
   v_archivos_vistos:=array_append(v_archivos_vistos,v_key);
 END LOOP;

 IF p_datos IS NULL OR jsonb_typeof(p_datos)<>'object'
    OR (p_datos->>'idProspecto') IS DISTINCT FROM p_prospecto::text
 THEN RAISE EXCEPTION 'DATOS_COMPRADOR_REQUERIDOS|Revise los datos del cliente antes de registrar.'; END IF;
 IF p_datos->'identidadVerificada' IS DISTINCT FROM 'true'::jsonb THEN
  RAISE EXCEPTION 'IDENTIDAD_NO_VERIFICADA|Debe confirmar el cotejo del documento del comprador.';
 END IF;
 PERFORM 1 FROM public.inm_lotes WHERE id_lote=p_lote FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'LOTE_NO_DISPONIBLE|Lote inexistente.'; END IF;
 -- Esta confirmación queda vinculada exactamente a la política aceptada.
 PERFORM 1 FROM public.cfg_fin_politica_activa WHERE id=1 FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'POLITICA_NO_DISPONIBLE|No hay política activa.'; END IF;
 IF coalesce(p_pago->>'idPoliticaEsperada','') !~ '^[1-9][0-9]{0,17}$' THEN
   RAISE EXCEPTION 'POLITICA_REQUERIDA|Actualice el formulario y confirme nuevamente las condiciones.';
 END IF;
 v_id_politica_esperada:=(p_pago->>'idPoliticaEsperada')::bigint;
 IF v_id_politica_esperada IS DISTINCT FROM
      (public.fn_fin_politica_para_venta_v1(p_prospecto,p_lote)->>'idPolitica')::bigint THEN
   RAISE EXCEPTION 'POLITICA_CAMBIO|La política cambió: revise cuotas e intereses antes de confirmar.';
 END IF;
 SELECT id_persona INTO STRICT v_persona FROM public.crm_prospectos
 WHERE id_prospecto=p_prospecto AND activo FOR UPDATE;
 PERFORM 1 FROM public.core_personas
 WHERE id_persona=v_persona AND activo FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'PERSONA_INVALIDA|La persona no esta activa.'; END IF;

 v_nombre:=btrim(coalesce(p_datos->>'nombres',''));
 v_paterno:=btrim(coalesce(p_datos->>'apellidoPaterno',''));
 v_materno:=btrim(coalesce(p_datos->>'apellidoMaterno',''));
 v_email:=lower(btrim(coalesce(p_datos->>'correo','')));
 v_telefono:=btrim(coalesce(p_datos->>'telefono',''));
 v_tipo:=upper(btrim(coalesce(p_datos->>'tipoDocumento','')));
 v_doc:=upper(btrim(coalesce(p_datos->>'numeroDocumento','')));
 v_direccion:=btrim(coalesce(p_datos->>'direccion',''));
 v_referencia:=btrim(coalesce(p_datos->>'referencia',''));
 v_motivo:=btrim(coalesce(p_datos->>'motivoContacto',''));
 v_mensaje:=btrim(coalesce(p_datos->>'mensaje',''));
 IF v_nombre !~ '^[A-Za-zÁÉÍÓÚÜÑáéíóúüñ]+([ -][A-Za-zÁÉÍÓÚÜÑáéíóúüñ]+)*$'
    OR length(v_nombre)<2 OR length(v_nombre)>120
    OR v_paterno !~ '^[A-Za-zÁÉÍÓÚÜÑáéíóúüñ]+([ -][A-Za-zÁÉÍÓÚÜÑáéíóúüñ]+)*$'
    OR length(v_paterno)<2 OR length(v_paterno)>80
    OR (v_materno<>'' AND
       (v_materno !~ '^[A-Za-zÁÉÍÓÚÜÑáéíóúüñ]+([ -][A-Za-zÁÉÍÓÚÜÑáéíóúüñ]+)*$'
       OR length(v_materno)>80))
    OR length(concat_ws(' ',v_nombre,v_paterno,nullif(v_materno,'')))>150
    OR v_email !~ '^[a-z0-9._%+\-]+@[a-z0-9.\-]+\.[a-z]{2,}$'
    OR length(v_email)>180 OR v_telefono !~ '^([0-9]{7,15}|\+[1-9][0-9]{6,14})$'
    OR length(v_direccion)=0 OR length(v_direccion)>255
    OR length(v_referencia)>255 OR length(v_motivo)>150
    OR length(v_mensaje)>4000
 THEN RAISE EXCEPTION 'DATOS_COMPRADOR_INVALIDOS|Revise los datos personales, contacto y dirección del comprador.'; END IF;
 IF NOT (CASE v_tipo
   WHEN 'DNI' THEN v_doc ~ '^[0-9]{8}$'
   WHEN 'RUC' THEN v_doc ~ '^[0-9]{11}$'
   WHEN 'CE' THEN v_doc ~ '^[0-9]{9,12}$'
   WHEN 'PASAPORTE' THEN v_doc ~ '^[A-Z0-9]{6,20}$'
   ELSE false END)
 THEN RAISE EXCEPTION 'DOCUMENTO_INVALIDO|El documento no cumple el formato indicado.'; END IF;
 SELECT id_tipo_documento INTO v_doc_tipo FROM public.cfg_tipos_documento
 WHERE codigo=v_tipo AND activo;
 SELECT id_origen_prospecto INTO v_origen FROM public.cfg_origenes_prospecto
 WHERE codigo=p_datos->>'origenCodigo' AND activo;
 IF v_doc_tipo IS NULL OR v_origen IS NULL
 THEN RAISE EXCEPTION 'CATALOGO_INVALIDO|Documento u origen no valido.'; END IF;
 IF coalesce(p_datos->>'idProyectoInteres','') !~ '^[0-9]+$'
 THEN RAISE EXCEPTION 'PROYECTO_INVALIDO|Seleccione un proyecto.'; END IF;
 v_proyecto:=(p_datos->>'idProyectoInteres')::bigint;
 IF NOT EXISTS(SELECT 1 FROM public.inm_proyectos WHERE id_proyecto=v_proyecto AND activo)
 THEN RAISE EXCEPTION 'PROYECTO_INVALIDO|Proyecto inactivo o inexistente.'; END IF;
 -- Evita registrar la adquisición bajo un interés de proyecto distinto al lote real.
 IF v_proyecto IS DISTINCT FROM (SELECT l.id_proyecto FROM public.inm_lotes l WHERE l.id_lote=p_lote AND l.activo)
 THEN RAISE EXCEPTION 'PROYECTO_INVALIDO|La ficha contractual no coincide con el proyecto del lote.'; END IF;

 -- Un cambio en documentos/contactos verificados requiere su flujo formal de evidencias.
 SELECT d.id_persona_documento,d.id_tipo_documento,d.numero_documento,d.verificado
 INTO v_doc_id,v_actual_tipo,v_valor,v_verificado
 FROM public.core_personas_documentos d
 WHERE d.id_persona=v_persona AND d.activo
 ORDER BY d.principal DESC,d.id_persona_documento DESC LIMIT 1 FOR UPDATE;
 IF v_doc_id IS NOT NULL AND
     (v_actual_tipo<>v_doc_tipo OR upper(btrim(v_valor))<>v_doc) THEN
   IF v_verificado THEN
     RAISE EXCEPTION 'DOCUMENTO_VERIFICADO|El cambio requiere revision documental con evidencias.';
   END IF;
   UPDATE public.core_personas_documentos SET
     id_tipo_documento=v_doc_tipo,numero_documento=v_doc,verificado=false,
     fecha_actualizacion=now()
   WHERE id_persona_documento=v_doc_id;
 ELSIF v_doc_id IS NULL THEN
   INSERT INTO public.core_personas_documentos(
     id_persona,id_tipo_documento,numero_documento,principal,verificado
   ) VALUES(v_persona,v_doc_tipo,v_doc,true,false);
 END IF;

 -- El cotejo expreso de identidad se guarda atomicamente con la venta pendiente.
 SELECT count(*) INTO v_cantidad_documentos FROM public.core_personas_documentos d
 WHERE d.id_persona=v_persona AND d.principal IS TRUE AND d.activo IS TRUE
  AND d.id_tipo_documento=v_doc_tipo AND upper(btrim(d.numero_documento))=v_doc;
 IF v_cantidad_documentos <> 1 OR EXISTS (
  SELECT 1 FROM public.core_personas_documentos d
  WHERE d.id_persona<>v_persona AND d.id_tipo_documento=v_doc_tipo
   AND upper(btrim(d.numero_documento))=v_doc
 ) THEN
  RAISE EXCEPTION 'IDENTIDAD_NO_APTA|Documento principal ambiguo, duplicado o inconsistente.';
 END IF;
 UPDATE public.core_personas_documentos SET verificado=TRUE,fecha_actualizacion=now()
 WHERE id_persona=v_persona AND principal IS TRUE AND activo IS TRUE
  AND id_tipo_documento=v_doc_tipo AND upper(btrim(numero_documento))=v_doc;

 SELECT id_tipo_contacto INTO STRICT v_tipo_contacto FROM public.cfg_tipos_contacto
 WHERE codigo='EMAIL' AND activo;
 SELECT id_persona_contacto,valor,verificado INTO v_contacto_id,v_valor,v_verificado
 FROM public.core_personas_contactos
 WHERE id_persona=v_persona AND id_tipo_contacto=v_tipo_contacto AND activo
 ORDER BY principal DESC,id_persona_contacto DESC LIMIT 1 FOR UPDATE;
 IF v_contacto_id IS NOT NULL AND lower(btrim(v_valor))<>v_email THEN
   IF v_verificado THEN
     RAISE EXCEPTION 'CORREO_VERIFICADO|El cambio de correo requiere confirmacion de identidad.';
   END IF;
   UPDATE public.core_personas_contactos SET valor=v_email,verificado=false,
      fecha_actualizacion=now() WHERE id_persona_contacto=v_contacto_id;
 ELSIF v_contacto_id IS NULL THEN
   INSERT INTO public.core_personas_contactos(
     id_persona,id_tipo_contacto,valor,principal,verificado,permite_notificaciones)
   VALUES(v_persona,v_tipo_contacto,v_email,true,false,false);
 END IF;

 SELECT id_tipo_contacto INTO STRICT v_tipo_contacto FROM public.cfg_tipos_contacto
 WHERE codigo='CELULAR' AND activo;
 v_contacto_id:=NULL;v_valor:=NULL;v_verificado:=NULL;
 SELECT id_persona_contacto,valor,verificado INTO v_contacto_id,v_valor,v_verificado
 FROM public.core_personas_contactos
 WHERE id_persona=v_persona AND id_tipo_contacto=v_tipo_contacto AND activo
 ORDER BY principal DESC,id_persona_contacto DESC LIMIT 1 FOR UPDATE;
 IF v_contacto_id IS NOT NULL AND regexp_replace(v_valor,'[ ()-]','','g')<>v_telefono THEN
   IF v_verificado THEN
     RAISE EXCEPTION 'TELEFONO_VERIFICADO|El cambio de telefono requiere verificacion.';
   END IF;
   UPDATE public.core_personas_contactos SET valor=v_telefono,verificado=false,
      fecha_actualizacion=now() WHERE id_persona_contacto=v_contacto_id;
 ELSIF v_contacto_id IS NULL THEN
   INSERT INTO public.core_personas_contactos(
     id_persona,id_tipo_contacto,valor,principal,verificado,permite_notificaciones)
   VALUES(v_persona,v_tipo_contacto,v_telefono,true,false,false);
 END IF;

 -- Resolver jerarquía real desde el catálogo de ubicaciones:
 IF coalesce(p_datos->>'idPais','') !~ '^[0-9]+$'
    OR coalesce(p_datos->>'idDepartamento','') !~ '^[0-9]+$'
    OR coalesce(p_datos->>'idProvincia','') !~ '^[0-9]+$'
    OR coalesce(p_datos->>'idDistrito','') !~ '^[0-9]+$'
 THEN
   RAISE EXCEPTION 'UBICACION_INVALIDA|Seleccione país, departamento, provincia y distrito.';
 END IF;
 v_id_pais:=(p_datos->>'idPais')::bigint;
 v_id_departamento:=(p_datos->>'idDepartamento')::bigint;
 v_id_provincia:=(p_datos->>'idProvincia')::bigint;
 v_id_distrito:=(p_datos->>'idDistrito')::bigint;

 SELECT pais.nombre,dep.nombre,prov.nombre,dist.nombre
 INTO v_pais,v_departamento,v_provincia,v_distrito
 FROM public.cfg_ubicaciones_geograficas pais
 JOIN public.cfg_ubicaciones_geograficas dep
   ON dep.id_ubicacion_padre=pais.id_ubicacion
 JOIN public.cfg_ubicaciones_geograficas prov
   ON prov.id_ubicacion_padre=dep.id_ubicacion
 JOIN public.cfg_ubicaciones_geograficas dist
   ON dist.id_ubicacion_padre=prov.id_ubicacion
 WHERE pais.id_ubicacion=v_id_pais AND pais.tipo='PAIS'
   AND pais.pais_iso2='PE'
   AND dep.id_ubicacion=v_id_departamento AND dep.tipo='DEPARTAMENTO'
   AND prov.id_ubicacion=v_id_provincia AND prov.tipo='PROVINCIA'
   AND dist.id_ubicacion=v_id_distrito AND dist.tipo='DISTRITO'
   AND pais.activo AND dep.activo AND prov.activo AND dist.activo
   AND pais.estado_verificacion='VALIDADO'
   AND dep.estado_verificacion='VALIDADO'
   AND prov.estado_verificacion='VALIDADO'
   AND dist.estado_verificacion='VALIDADO';
 IF NOT FOUND THEN
   RAISE EXCEPTION 'UBICACION_INVALIDA|La ubicación no corresponde a la jerarquía seleccionada.';
 END IF;

 -- Estado civil solicitado para la preparación contractual.
 v_estado_civil:=upper(trim(coalesce(p_datos->>'estadoCivil','')));
 IF v_estado_civil NOT IN ('SOLTERO','CASADO','DIVORCIADO','VIUDO') THEN
    RAISE EXCEPTION 'ESTADO_CIVIL_INVALIDO|Seleccione un estado civil válido.';
 END IF;
 IF v_estado_civil='CASADO' THEN
    v_conyuge:=p_datos->'conyuge';
    IF v_conyuge IS NULL OR jsonb_typeof(v_conyuge)<>'object' THEN
      RAISE EXCEPTION 'CONYUGE_REQUERIDO|Complete la información del cónyuge.';
    END IF;
    v_conyuge_nombres:=trim(coalesce(v_conyuge->>'nombres',''));
    v_conyuge_paterno:=trim(coalesce(v_conyuge->>'apellidoPaterno',''));
    v_conyuge_materno:=trim(coalesce(v_conyuge->>'apellidoMaterno',''));
    v_conyuge_telefono:=trim(coalesce(v_conyuge->>'telefono',''));
    v_conyuge_correo:=lower(trim(coalesce(v_conyuge->>'correo','')));
    v_conyuge_tipo:=upper(trim(coalesce(v_conyuge->>'tipoDocumento','')));
    v_conyuge_documento:=upper(trim(coalesce(v_conyuge->>'numeroDocumento','')));
    IF v_conyuge_nombres !~ '^[A-Za-zÁÉÍÓÚÜÑáéíóúüñ]+([ -][A-Za-zÁÉÍÓÚÜÑáéíóúüñ]+)*$'
       OR length(v_conyuge_nombres)<2 OR length(v_conyuge_nombres)>120
       OR v_conyuge_paterno !~ '^[A-Za-zÁÉÍÓÚÜÑáéíóúüñ]+([ -][A-Za-zÁÉÍÓÚÜÑáéíóúüñ]+)*$'
       OR length(v_conyuge_paterno)<2 OR length(v_conyuge_paterno)>80
       OR (v_conyuge_materno<>'' AND (length(v_conyuge_materno)>80 OR
          v_conyuge_materno !~ '^[A-Za-zÁÉÍÓÚÜÑáéíóúüñ]+([ -][A-Za-zÁÉÍÓÚÜÑáéíóúüñ]+)*$'))
       OR v_conyuge_telefono !~ '^([0-9]{7,15}|\+[1-9][0-9]{6,14})$'
       OR v_conyuge_correo !~ '^[a-z0-9._%+\-]+@[a-z0-9.\-]+\.[a-z]{2,}$'
       OR length(v_conyuge_correo)>180
       OR NOT (CASE v_conyuge_tipo
         WHEN 'DNI' THEN v_conyuge_documento ~ '^[0-9]{8}$'
         WHEN 'RUC' THEN v_conyuge_documento ~ '^[0-9]{11}$'
         WHEN 'CE' THEN v_conyuge_documento ~ '^[0-9]{9,12}$'
         WHEN 'PASAPORTE' THEN v_conyuge_documento ~ '^[A-Z0-9]{6,20}$'
         ELSE false END)
       OR (v_conyuge_tipo=v_tipo AND v_conyuge_documento=v_doc)
    THEN
      RAISE EXCEPTION 'CONYUGE_INVALIDO|Revise nombres, contacto y documento del cónyuge.';
    END IF;
 END IF;

 UPDATE public.core_personas SET estado_civil_codigo=v_estado_civil
  WHERE id_persona=v_persona;
 IF v_estado_civil='CASADO' THEN
   INSERT INTO public.core_personas_conyuges(
    id_persona,nombres,apellido_paterno,apellido_materno,
    telefono,correo,tipo_documento,numero_documento,activo,fecha_actualizacion)
   VALUES(v_persona,v_conyuge_nombres,v_conyuge_paterno,nullif(v_conyuge_materno,''),
     v_conyuge_telefono,v_conyuge_correo,v_conyuge_tipo,v_conyuge_documento,true,now())
   ON CONFLICT(id_persona) DO UPDATE SET
     nombres=excluded.nombres,apellido_paterno=excluded.apellido_paterno,
     apellido_materno=excluded.apellido_materno,telefono=excluded.telefono,
     correo=excluded.correo,tipo_documento=excluded.tipo_documento,
     numero_documento=excluded.numero_documento,activo=true,fecha_actualizacion=now();
 ELSE
   UPDATE public.core_personas_conyuges SET activo=false,fecha_actualizacion=now()
   WHERE id_persona=v_persona;
 END IF;

 UPDATE public.core_personas SET nombres=v_nombre,apellido_paterno=v_paterno,
   apellido_materno=nullif(v_materno,''),fecha_actualizacion=now()
 WHERE id_persona=v_persona;

 SELECT id_persona_direccion INTO v_dir_id
 FROM public.core_personas_direcciones WHERE id_persona=v_persona AND activo
 ORDER BY principal DESC,id_persona_direccion DESC LIMIT 1 FOR UPDATE;
 IF v_dir_id IS NOT NULL THEN
   UPDATE public.core_personas_direcciones
   SET direccion=v_direccion,referencia=nullif(v_referencia,''),
       pais=v_pais,departamento=v_departamento,
       provincia=v_provincia,distrito=v_distrito,
       fecha_actualizacion=now()
   WHERE id_persona_direccion=v_dir_id;
 ELSE
   INSERT INTO public.core_personas_direcciones(
     id_persona,tipo,direccion,referencia,pais,departamento,
     provincia,distrito,principal
   ) VALUES(
     v_persona,'DOMICILIO',v_direccion,nullif(v_referencia,''),
     v_pais,v_departamento,v_provincia,v_distrito,true);
 END IF;
 -- En recompra preservar el canal de captación histórico del prospecto original.
 UPDATE public.crm_prospectos SET id_origen_prospecto=v_origen,
   fecha_actualizacion=now()
 WHERE id_prospecto=p_prospecto AND NOT EXISTS (
   SELECT 1 FROM public.cfg_estados_prospecto e
   WHERE e.id_estado_prospecto=crm_prospectos.id_estado_prospecto
     AND e.codigo='CONVERTIDO'
 );
 UPDATE public.crm_prospectos_intereses
   SET fecha_interes=now(),fecha_actualizacion=now()
 WHERE id_prospecto=p_prospecto AND id_proyecto=v_proyecto AND activo;
 IF NOT FOUND THEN
   INSERT INTO public.crm_prospectos_intereses(id_prospecto,id_proyecto,activo)
   VALUES(p_prospecto,v_proyecto,true);
 END IF;

 SELECT id_asesor INTO v_asignado FROM public.com_asignaciones_prospecto
 WHERE id_prospecto_vigente=p_prospecto AND fecha_fin IS NULL LIMIT 1;
 IF p_datos ? 'idAsesor' AND p_datos->>'idAsesor' IS NOT NULL THEN
   IF (p_datos->>'idAsesor') !~ '^[0-9]+$'
   THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Seleccione un asesor valido.'; END IF;
   v_nuevo_asesor:=(p_datos->>'idAsesor')::bigint;
   IF v_nuevo_asesor IS DISTINCT FROM v_asignado THEN
     IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'crm.edit'::varchar),false)
       OR NOT EXISTS(
         SELECT 1 FROM public.seg_usuarios_roles ur JOIN public.seg_roles r ON r.id_rol=ur.id_rol
         WHERE ur.id_usuario=p_actor AND ur.activo AND ur.fecha_revocacion IS NULL AND r.activo
           AND coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'sales.reassign_advisor'::varchar),false)
       ) THEN RAISE EXCEPTION 'DENEGADO|Solo Gerencia o Supervisor comercial pueden reasignar asesor.'; END IF;
     PERFORM public.sp_crm_asignar_asesor_v3(
       p_actor,p_prospecto,v_nuevo_asesor,'Reasignacion durante validacion contractual');
   END IF;
 END IF;

 -- Crear una venta y vincular su cliente en el mismo contexto transaccional.
 v_resultado:=public.sp_crm_registrar_venta_pendiente_v10(
   p_actor,p_prospecto,p_lote,p_modalidad,p_monto_total,
   p_monto_inicial,p_numero_cuotas,p_tasa_mensual_pct,p_observaciones);
 -- El registro sigue siendo pendiente de auditoría; no constituye pago aprobado.
 v_id_venta:=(v_resultado->>'idVenta')::bigint;
 v_monto_objetivo:=CASE WHEN p_modalidad='FINANCIADA'
   THEN (v_resultado->>'montoInicialAdicional')::numeric
   ELSE (v_resultado->>'saldoContado')::numeric END;
 IF v_monto_objetivo IS NULL THEN
   v_monto_objetivo:=p_monto_total-coalesce((v_resultado->>'montoReservaAplicable')::numeric,0);
 END IF;
 IF (v_monto_objetivo>0 AND v_cantidad NOT BETWEEN 1 AND 8) OR (v_monto_objetivo=0 AND v_cantidad<>0) THEN
   RAISE EXCEPTION 'VOUCHER_REQUERIDO|Adjunte comprobantes para cubrir el importe exigido; si no hay pago, no adjunte comprobante.';
 END IF;
 IF v_monto_objetivo>0 THEN PERFORM sgi_finanzas_privado.fn_fin_validar_cuenta_declarada_v3((p_pago->>'idCuentaFinanciera')::bigint,(SELECT id_moneda FROM public.ven_ventas WHERE id_venta=v_id_venta),v_id_metodo); END IF;
 INSERT INTO public.ven_ventas_medios_pago(
   id_venta,id_metodo_pago,numero_operacion,monto_pendiente_revision,
   tipo_abono,id_usuario_registro
 ) VALUES (v_id_venta,v_id_metodo,nullif(v_numero_operacion,''),
   v_monto_objetivo,CASE WHEN p_modalidad='FINANCIADA' THEN 'INICIAL' ELSE 'CONTADO' END,p_actor);
 FOR v_archivo IN SELECT value FROM jsonb_array_elements(v_archivos) LOOP
   INSERT INTO public.ven_ventas_comprobantes(
     id_venta,clave_archivo,nombre_archivo,tipo_mime,tamanio_bytes)
   VALUES (v_id_venta,v_archivo->>'claveArchivo',
     v_archivo->>'nombreArchivo',v_archivo->>'tipoMime',
     (v_archivo->>'tamanioBytes')::bigint);
 END LOOP;
 IF v_monto_objetivo>0 THEN
 IF coalesce(p_pago->>'fechaOperacion','') !~ '^\d{4}-\d{2}-\d{2}
 INSERT INTO public.crm_ventas_datos_comprador(
   id_venta,id_prospecto,id_persona,id_usuario_revision,datos_revisados
 ) VALUES(
   (v_resultado->>'idVenta')::bigint,p_prospecto,v_persona,p_actor,
   p_datos||jsonb_build_object('revisadoEn',now(),'modalidad',p_modalidad,
     'idLote',p_lote,'precioVenta',p_monto_total)
 );
 PERFORM public.sp_registrar_auditoria(
  p_actor,'CRM','VERIFICAR_IDENTIDAD_COMPRADOR','core_personas_documentos',
  v_persona::varchar,'EXITOSO',
  'Cotejo de identidad efectuado al registrar la venta pendiente.',
  jsonb_build_object('idPersona',v_persona,'idProspecto',p_prospecto,
   'idVenta',v_id_venta,'tipoDocumento',v_tipo)
 );
 RETURN v_resultado||jsonb_build_object('datosCompradorRevisados',true,'identidadVerificada',true,'habilitadoFinanzas',sgi_finanzas_privado.fn_fin_venta_lista_contrato_v1(v_id_venta),'mensaje','Solicitud registrada. El contrato requiere validación financiera previa.');
END $function$ THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Declare la fecha real del comprobante.'; END IF;
 IF (p_pago->>'fechaOperacion')::date NOT BETWEEN DATE '2000-01-01' AND (now() AT TIME ZONE 'America/Lima')::date THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Fecha bancaria inválida.'; END IF;
 UPDATE public.ven_ventas_medios_pago SET id_cuenta_declarada=(p_pago->>'idCuentaFinanciera')::bigint,fecha_operacion_declarada=(p_pago->>'fechaOperacion')::date WHERE id_venta=v_id_venta;
 END IF;
 INSERT INTO public.crm_ventas_datos_comprador(
   id_venta,id_prospecto,id_persona,id_usuario_revision,datos_revisados
 ) VALUES(
   (v_resultado->>'idVenta')::bigint,p_prospecto,v_persona,p_actor,
   p_datos||jsonb_build_object('revisadoEn',now(),'modalidad',p_modalidad,
     'idLote',p_lote,'precioVenta',p_monto_total)
 );
 PERFORM public.sp_registrar_auditoria(
  p_actor,'CRM','VERIFICAR_IDENTIDAD_COMPRADOR','core_personas_documentos',
  v_persona::varchar,'EXITOSO',
  'Cotejo de identidad efectuado al registrar la venta pendiente.',
  jsonb_build_object('idPersona',v_persona,'idProspecto',p_prospecto,
   'idVenta',v_id_venta,'tipoDocumento',v_tipo)
 );
 RETURN v_resultado||jsonb_build_object('datosCompradorRevisados',true,'identidadVerificada',true,'habilitadoFinanzas',sgi_finanzas_privado.fn_fin_venta_lista_contrato_v1(v_id_venta),'mensaje','Solicitud registrada. El contrato requiere validación financiera previa.');
END $function$;

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_crm_preparar_subsanacion_venta_v3(p_actor bigint, p_venta bigint, p_observacion uuid, p_nombre character varying, p_mime character varying, p_tamano bigint, p_ref character varying,p_cuenta bigint,p_fecha date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE ctx jsonb; item jsonb; v_id uuid:=gen_random_uuid(); prospecto bigint; lote bigint; clave text; ref text:=nullif(btrim(p_ref),'');
BEGIN
 IF p_observacion IS NULL OR length(btrim(coalesce(p_nombre,''))) NOT BETWEEN 1 AND 255
 OR p_nombre ~ '[[:cntrl:]/]' OR strpos(p_nombre,chr(92))>0
 OR p_mime IS NULL OR p_mime NOT IN ('application/pdf','image/jpeg','image/png','image/webp')
 OR p_tamano IS NULL OR p_tamano NOT BETWEEN 1 AND 5242880 OR length(coalesce(ref,''))>80
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Comprobante o referencia inválidos.'; END IF;
 IF NOT sgi_finanzas_privado.fn_crm_puede_subsanar_venta_v1(p_actor,p_venta)
 THEN RAISE EXCEPTION 'DENEGADO|No tiene acceso comercial a esta venta.'; END IF;
 PERFORM 1 FROM public.ven_ventas_medios_pago WHERE id_venta=p_venta FOR UPDATE;
 ctx:=sgi_finanzas_privado.sp_crm_subsanaciones_venta_v1(p_actor,p_venta);
 SELECT i INTO item FROM jsonb_array_elements(ctx->'items') i WHERE i->>'idObservacion'=p_observacion::text;
 IF item IS NULL THEN RAISE EXCEPTION 'SUBSANACION_NO_APTA|La observación ya no admite corrección.'; END IF;
 IF p_fecha IS NULL OR p_fecha NOT BETWEEN DATE '2000-01-01' AND (now() AT TIME ZONE 'America/Lima')::date OR p_cuenta IS NULL THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Declare la cuenta y fecha del comprobante.'; END IF;
 PERFORM sgi_finanzas_privado.fn_fin_validar_cuenta_declarada_v3(p_cuenta,(SELECT id_moneda FROM public.ven_ventas WHERE id_venta=p_venta),(SELECT id_metodo_pago FROM public.ven_ventas_medios_pago WHERE id_venta=p_venta));
 IF (SELECT count(*) FROM public.ven_ventas_comprobantes WHERE id_venta=p_venta)>1 THEN RAISE EXCEPTION 'SUBSANACION_NO_APTA|Los comprobantes múltiples requieren regularización individual de datos bancarios.'; END IF;
 IF ctx->>'metodo'='EFECTIVO' THEN ref:=NULL;
 ELSIF length(coalesce(ref,''))<4 THEN RAISE EXCEPTION 'REFERENCIA_OBLIGATORIA|Indique la referencia correcta.'; END IF;
 SELECT pr.id_prospecto,v.id_lote INTO prospecto,lote FROM public.ven_ventas v
 JOIN public.ven_ventas_clientes vc ON vc.id_venta=v.id_venta AND vc.titular
 JOIN public.crm_clientes cl USING(id_cliente) JOIN public.crm_prospectos pr ON pr.id_persona=cl.id_persona
 WHERE v.id_venta=p_venta AND public.fn_crm_puede_consultar_prospecto(p_actor,pr.id_prospecto)
 ORDER BY pr.id_prospecto DESC LIMIT 1;
 IF prospecto IS NULL THEN RAISE EXCEPTION 'DENEGADO|Sin titular de su cartera.'; END IF;
 clave:='ventas/p-'||prospecto||'/l-'||lote||'/'||v_id||'.'||CASE p_mime WHEN 'application/pdf' THEN 'pdf' WHEN 'image/jpeg' THEN 'jpg' WHEN 'image/png' THEN 'png' ELSE 'webp' END;
 INSERT INTO sgi_finanzas_privado.venta_subsanaciones_comerciales_v1(id_carga,id_venta,id_observacion,id_comprobante,id_actor,clave_archivo,nombre_archivo,tipo_mime,tamanio_bytes,numero_operacion,id_cuenta_declarada,fecha_operacion_declarada)
 VALUES(v_id,p_venta,p_observacion,(item->>'idComprobante')::bigint,p_actor,clave,btrim(p_nombre),p_mime,p_tamano,ref,p_cuenta,p_fecha);
 RETURN jsonb_build_object('idCarga',v_id,'bucket','vouchers-ventas-private','claveArchivo',clave,'tipoMime',p_mime,'maxBytes',5242880,'expiresInSeconds',900);
END $function$;

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_crm_confirmar_subsanacion_venta_v2(p_actor bigint, p_carga uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE r sgi_finanzas_privado.venta_subsanaciones_comerciales_v1%ROWTYPE; ctx jsonb; previo jsonb; referencia text; resultado bigint; desglose record;
BEGIN
 SELECT * INTO r FROM sgi_finanzas_privado.venta_subsanaciones_comerciales_v1 WHERE id_carga=p_carga;
 IF NOT FOUND OR r.id_actor IS DISTINCT FROM p_actor OR NOT sgi_finanzas_privado.fn_crm_puede_subsanar_venta_v1(p_actor,r.id_venta)
 THEN RAISE EXCEPTION 'DENEGADO|Carga ajena o inexistente.'; END IF;
 PERFORM 1 FROM public.ven_ventas_medios_pago WHERE id_venta=r.id_venta FOR UPDATE;
 SELECT * INTO r FROM sgi_finanzas_privado.venta_subsanaciones_comerciales_v1 WHERE id_carga=p_carga FOR UPDATE;
 IF r.finalizado_en IS NOT NULL THEN RETURN jsonb_build_object('idVenta',r.id_venta,'idComprobante',r.id_comprobante_resultado,'estadoRevision','PENDIENTE','reutilizado',true); END IF;
 IF r.id_cuenta_declarada IS NULL OR r.fecha_operacion_declarada IS NULL THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Prepare una nueva subsanación con datos bancarios completos.'; END IF;
 IF r.expira_en<now() THEN RAISE EXCEPTION 'CARGA_EXPIRADA|Prepare otra carga.'; END IF;
 ctx:=sgi_finanzas_privado.sp_crm_subsanaciones_venta_v1(p_actor,r.id_venta);
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(ctx->'items') i WHERE i->>'idObservacion'=r.id_observacion::text
 AND (i->>'idComprobante')::bigint IS NOT DISTINCT FROM r.id_comprobante)
 THEN RAISE EXCEPTION 'SUBSANACION_NO_APTA|La observación cambió; vuelva a consultar.'; END IF;
 IF NOT EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='vouchers-ventas-private' AND o.name=r.clave_archivo
 AND o.archived_at IS NULL AND o.is_delete_marker=false AND lower(coalesce(o.metadata->>'mimetype',''))=r.tipo_mime
 AND coalesce((o.metadata->>'size')::bigint,0)=r.tamanio_bytes)
 THEN RAISE EXCEPTION 'ARCHIVO_NO_VERIFICABLE|No se completó la carga privada.'; END IF;
 IF r.id_comprobante IS NULL THEN
   SELECT numero_operacion INTO referencia FROM public.ven_ventas_medios_pago WHERE id_venta=r.id_venta;
   INSERT INTO public.ven_ventas_comprobantes(id_venta,clave_archivo,nombre_archivo,tipo_mime,tamanio_bytes,estado_revision)
   VALUES(r.id_venta,r.clave_archivo,r.nombre_archivo,r.tipo_mime,r.tamanio_bytes,'PENDIENTE') RETURNING id_comprobante INTO resultado;
   UPDATE public.ven_ventas_medios_pago SET numero_operacion=r.numero_operacion WHERE id_venta=r.id_venta;
 ELSE
   SELECT to_jsonb(c) INTO previo FROM public.ven_ventas_comprobantes c WHERE c.id_venta=r.id_venta AND c.id_comprobante=r.id_comprobante AND c.estado_revision='PENDIENTE' FOR UPDATE;
   IF NOT FOUND THEN RAISE EXCEPTION 'SUBSANACION_NO_APTA|No se puede reemplazar un comprobante aprobado.'; END IF;
   SELECT d.* INTO desglose FROM public.fin_ventas_desglose_comprobantes_v1 d WHERE d.id_venta=r.id_venta AND d.id_comprobante=r.id_comprobante FOR UPDATE;
   IF FOUND THEN
     IF desglose.estado<>'OBSERVADO' OR desglose.id_pago IS NOT NULL THEN RAISE EXCEPTION 'SUBSANACION_NO_APTA|El abono no está observado.'; END IF;
     referencia:=desglose.numero_operacion;
     IF r.numero_operacion IS NOT NULL AND EXISTS(SELECT 1 FROM public.fin_ventas_desglose_comprobantes_v1 d
        WHERE d.id_venta=r.id_venta AND d.id_desglose<>desglose.id_desglose AND lower(btrim(d.numero_operacion))=lower(r.numero_operacion))
     THEN RAISE EXCEPTION 'REFERENCIA_DUPLICADA|Otro comprobante usa esta referencia.'; END IF;
     INSERT INTO public.fin_ventas_desglose_eventos_v1(id_venta,id_comprobante,id_actor,accion,datos)
     VALUES(r.id_venta,r.id_comprobante,p_actor,'REEMPLAZAR_DESGLOSE',jsonb_build_object('evento','SUBSANACION_COMERCIAL','anterior',to_jsonb(desglose),'idCarga',p_carga));
     UPDATE public.fin_ventas_desglose_comprobantes_v1 SET estado='PENDIENTE',numero_operacion=r.numero_operacion,id_revisor=NULL,fecha_revision=NULL,motivo=NULL WHERE id_desglose=desglose.id_desglose;
   ELSIF (SELECT count(*) FROM public.ven_ventas_comprobantes WHERE id_venta=r.id_venta)=1 THEN
     SELECT numero_operacion INTO referencia FROM public.ven_ventas_medios_pago WHERE id_venta=r.id_venta;
     UPDATE public.ven_ventas_medios_pago SET numero_operacion=r.numero_operacion WHERE id_venta=r.id_venta;
   ELSE
     -- Si Gerencia reinició el desglose, la referencia se volverá a cotejar al configurarlo.
     referencia:=NULL;
   END IF;
   UPDATE public.ven_ventas_comprobantes SET clave_archivo=r.clave_archivo,nombre_archivo=r.nombre_archivo,tipo_mime=r.tipo_mime,tamanio_bytes=r.tamanio_bytes,fecha_carga=now()
   WHERE id_venta=r.id_venta AND id_comprobante=r.id_comprobante RETURNING id_comprobante INTO resultado;
 END IF;
 UPDATE sgi_finanzas_privado.venta_subsanaciones_comerciales_v1 SET finalizado_en=now(),comprobante_anterior=previo,referencia_anterior=referencia,id_comprobante_resultado=resultado,
 datos_bancarios_anteriores=(SELECT jsonb_build_object('idCuenta',m.id_cuenta_declarada,'fechaOperacion',m.fecha_operacion_declarada) FROM public.ven_ventas_medios_pago m WHERE m.id_venta=r.id_venta) WHERE id_carga=p_carga;
 UPDATE public.ven_ventas_medios_pago SET id_cuenta_declarada=r.id_cuenta_declarada,fecha_operacion_declarada=r.fecha_operacion_declarada WHERE id_venta=r.id_venta;
 RETURN jsonb_build_object('idVenta',r.id_venta,'idComprobante',resultado,'estadoRevision','PENDIENTE','reutilizado',false,'dineroConfirmado',false);
END $function$;

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_crm_subsanaciones_venta_v1(p_actor bigint, p_venta bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE r jsonb;
BEGIN
 IF NOT sgi_finanzas_privado.fn_crm_puede_subsanar_venta_v1(p_actor,p_venta)
 THEN RAISE EXCEPTION 'DENEGADO|No tiene acceso comercial a esta venta.'; END IF;
 SELECT jsonb_build_object('metodo',mp.codigo,'idCuentaDeclarada',m.id_cuenta_declarada,'fechaOperacionDeclarada',m.fecha_operacion_declarada,'items',coalesce((
 SELECT jsonb_agg(jsonb_build_object('idObservacion',o.id_observacion,'idComprobante',o.id_comprobante,
 'motivo',o.motivo,'fecha',o.fecha,'nombreArchivo',c.nombre_archivo,
 'referencia',coalesce(d.numero_operacion,m.numero_operacion)) ORDER BY o.fecha DESC)
 FROM sgi_finanzas_privado.fn_fin_observaciones_pendientes_v1(p_venta) o
 LEFT JOIN public.ven_ventas_comprobantes c ON c.id_comprobante=o.id_comprobante AND c.id_venta=p_venta
 LEFT JOIN public.fin_ventas_desglose_comprobantes_v1 d ON d.id_comprobante=c.id_comprobante AND d.id_venta=p_venta
 WHERE (o.id_comprobante IS NULL AND NOT EXISTS(SELECT 1 FROM public.ven_ventas_comprobantes c2 WHERE c2.id_venta=p_venta))
 OR (c.estado_revision='PENDIENTE' AND (d.id_desglose IS NULL OR d.estado='OBSERVADO'))
 ),'[]'::jsonb))
 INTO r FROM public.ven_ventas_medios_pago m JOIN public.cfg_metodos_pago mp USING(id_metodo_pago)
 WHERE m.id_venta=p_venta AND m.estado_revision='PENDIENTE' AND m.monto_pendiente_revision>0
 AND sgi_finanzas_privado.fn_fin_venta_admite_revision_v1(p_venta);
 RETURN coalesce(r,jsonb_build_object('metodo',null,'items','[]'::jsonb));
END $function$;

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_ventas_cobros_filtros_v3(p_actor bigint, p_busqueda character varying DEFAULT NULL::character varying, p_pagina integer DEFAULT 1, p_tamano integer DEFAULT 20, p_proyecto bigint DEFAULT NULL::bigint, p_tipo character varying DEFAULT 'TODOS'::character varying, p_metodo character varying DEFAULT 'TODOS'::character varying, p_desde date DEFAULT NULL::date, p_hasta date DEFAULT NULL::date, p_cuenta bigint DEFAULT NULL::bigint, p_vista text DEFAULT 'TODOS'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_busqueda text:=lower(btrim(coalesce(p_busqueda,'')));
 v_resultado jsonb;
BEGIN
 IF p_actor IS NULL OR p_actor<=0 OR NOT coalesce(
   public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false
 ) THEN RAISE EXCEPTION 'DENEGADO|Se requiere finance.view para consultar cobros pendientes.'; END IF;
 IF length(v_busqueda)>120 OR p_pagina IS NULL OR p_pagina<1 OR p_pagina>10000
   OR p_tamano IS NULL OR p_tamano<1 OR p_tamano>100
 OR p_vista IS NULL OR p_vista NOT IN ('TODOS','PENDIENTES','CONCILIADAS','RECHAZADAS')
 OR (p_proyecto IS NOT NULL AND p_proyecto<=0) OR p_tipo IS NULL OR p_tipo NOT IN('TODOS','INICIAL','CONTADO')
 OR p_metodo IS NULL OR (p_metodo<>'TODOS' AND NOT EXISTS(SELECT 1 FROM public.cfg_metodos_pago WHERE codigo=p_metodo)) OR (p_desde IS NOT NULL AND p_hasta IS NOT NULL AND p_desde>p_hasta)
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Filtros de cobros pendientes inválidos.'; END IF;

 WITH base AS (
  SELECT
    v.id_venta AS "idVenta",
    v.codigo::text AS "codigoVenta",
    v.fecha_venta AS "fechaVenta",
    l.codigo::text AS "codigoLote",
    ip.nombre::text AS "proyecto",
    nullif(btrim(concat_ws(' ',cp.nombres,cp.apellido_paterno,cp.apellido_materno)),'')::text AS "comprador",
    m.tipo_abono::text AS "tipoAbono",
    mp.nombre::text AS "metodoPago", m.id_cuenta_declarada AS "idCuentaDeclarada",sgi_finanzas_privado.fn_fin_nombre_cuenta_v3(m.id_cuenta_declarada) AS "cuentaReceptora",
    m.numero_operacion::text AS "numeroOperacion",
    coalesce(m.fecha_operacion_declarada::text,(SELECT c.fecha_operacion::text FROM sgi_finanzas_privado.fin_iniciales_declaradas_venta_v2 x JOIN public.pag_cargas_voucher_inicial_v1 c USING(id_carga) WHERE x.id_venta=v.id_venta ORDER BY c.fecha_creacion DESC LIMIT 1)) AS "fechaOperacionDeclarada",
    f.estado AS "estadoFinanciero", rech.motivo AS "motivoRechazo", rech.fecha AS "fechaRechazo",
    (EXISTS(SELECT 1 FROM sgi_finanzas_privado.venta_subsanaciones_comerciales_v1 s JOIN public.ven_ventas_comprobantes co ON co.id_comprobante=s.id_comprobante_resultado WHERE s.id_venta=v.id_venta AND s.finalizado_en IS NOT NULL AND co.estado_revision='PENDIENTE') AND NOT EXISTS(SELECT 1 FROM sgi_finanzas_privado.fn_fin_observaciones_pendientes_v1(v.id_venta))) AS "subsanado",
    m.monto_pendiente_revision AS "montoOriginal",
    CASE WHEN f.estado IN ('CONCILIADA','RECHAZADA') THEN 0 ELSE greatest(0,m.monto_pendiente_revision-COALESCE((
      SELECT sum(d.monto) FROM public.fin_ventas_desglose_comprobantes_v1 d
      WHERE d.id_venta=v.id_venta AND d.estado='CONCILIADO'
    ),0)) END AS "montoPendiente",
    COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'idDesglose',d.id_desglose,'idComprobante',d.id_comprobante,
        'monto',d.monto,'numeroOperacion',d.numero_operacion,
        'estado',d.estado,'motivo',d.motivo,
        'idPago',d.id_pago,'idMovimiento',d.id_movimiento,
        'fechaRevision',d.fecha_revision
      ) ORDER BY d.id_desglose)
      FROM public.fin_ventas_desglose_comprobantes_v1 d WHERE d.id_venta=v.id_venta
    ),'[]'::jsonb) AS "desgloses",
    (SELECT COUNT(*)::int FROM public.fin_ventas_desglose_comprobantes_v1 d
      WHERE d.id_venta=v.id_venta AND d.estado='CONCILIADO') AS "comprobantesConciliados",
    (SELECT COUNT(*)::int FROM public.fin_ventas_desglose_comprobantes_v1 d
      WHERE d.id_venta=v.id_venta AND d.estado='APROBADO') AS "comprobantesAprobados",
    m.estado_revision::text AS "estadoRevision",
    EXISTS(SELECT 1 FROM sgi_finanzas_privado.fn_fin_observaciones_pendientes_v1(v.id_venta)) AS "subsanacionPendiente",
    COALESCE((SELECT jsonb_agg(o.id_comprobante) FROM sgi_finanzas_privado.fn_fin_observaciones_pendientes_v1(v.id_venta) o WHERE o.id_comprobante IS NOT NULL),'[]'::jsonb) AS "comprobantesObservados",
    (SELECT MIN(co.id_comprobante) FROM public.ven_ventas_comprobantes co
      WHERE co.id_venta=v.id_venta) AS "idComprobante",
    CASE WHEN ob.motivo IS NOT NULL THEN 'OBSERVADO' ELSE (SELECT rev.decision FROM public.fin_revisiones_comprobantes_venta_v1 rev WHERE rev.id_venta=v.id_venta ORDER BY rev.id_revision DESC LIMIT 1)::text END AS "ultimaDecision",
    coalesce(ob.motivo,(SELECT LEFT(rev.motivo,250) FROM public.fin_revisiones_comprobantes_venta_v1 rev WHERE rev.id_venta=v.id_venta ORDER BY rev.id_revision DESC LIMIT 1)::text) AS "observacion",
    ev.codigo::text AS "estadoVenta",
    con.codigo::text AS "codigoContrato",
    con.estado::text AS "estadoContrato",
    COALESCE((SELECT count(*) FROM public.ven_ventas_comprobantes co
      WHERE co.id_venta=v.id_venta),0)::integer AS "comprobantes",
    COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'idComprobante',c.id_comprobante,'nombreArchivo',c.nombre_archivo,
        'estadoRevision',c.estado_revision,'tipoMime',c.tipo_mime,
        'tamanioBytes',c.tamanio_bytes) ORDER BY c.id_comprobante)
      FROM public.ven_ventas_comprobantes c WHERE c.id_venta=v.id_venta
    ),'[]'::jsonb) AS "archivos"
  FROM public.ven_ventas_medios_pago m
  JOIN public.ven_ventas v ON v.id_venta=m.id_venta
  JOIN public.cfg_estados_venta ev ON ev.id_estado_venta=v.id_estado_venta
  JOIN public.inm_lotes l ON l.id_lote=v.id_lote
  JOIN public.inm_proyectos ip ON ip.id_proyecto=l.id_proyecto
  JOIN public.cfg_metodos_pago mp ON mp.id_metodo_pago=m.id_metodo_pago
  LEFT JOIN LATERAL (
    SELECT ct.codigo, ec.codigo AS estado
    FROM public.ven_contratos ct
    JOIN public.cfg_estados_contrato ec ON ec.id_estado_contrato=ct.id_estado_contrato
    WHERE ct.id_venta=v.id_venta
    ORDER BY ct.id_contrato DESC LIMIT 1
  ) con ON true
  LEFT JOIN public.ven_ventas_clientes vc ON vc.id_venta=v.id_venta AND vc.titular
  LEFT JOIN public.crm_clientes cl ON cl.id_cliente=vc.id_cliente
  LEFT JOIN public.core_personas cp ON cp.id_persona=cl.id_persona
  LEFT JOIN LATERAL (SELECT o.motivo FROM sgi_finanzas_privado.venta_observaciones_v1 o WHERE o.id_venta=v.id_venta AND o.observado_en IS NOT NULL AND o.id_comprobante IS NULL AND o.id_desglose IS NULL ORDER BY o.observado_en DESC,o.id_observacion LIMIT 1) ob ON NOT EXISTS(SELECT 1 FROM public.ven_ventas_comprobantes cc WHERE cc.id_venta=v.id_venta)
  LEFT JOIN sgi_finanzas_privado.ventas_rechazos_definitivos_v1 rech ON rech.id_venta=v.id_venta
  CROSS JOIN LATERAL (SELECT CASE WHEN rech.id_venta IS NOT NULL THEN 'RECHAZADA'
    WHEN EXISTS(SELECT 1 FROM public.fin_revisiones_comprobantes_venta_v1 rv JOIN public.pag_pagos p ON p.id_pago=rv.id_pago JOIN public.cfg_estados_pago ep USING(id_estado_pago) WHERE rv.id_venta=v.id_venta AND rv.id_movimiento IS NOT NULL AND ep.codigo='CONFIRMADO')
      OR (EXISTS(SELECT 1 FROM public.fin_ventas_desglose_comprobantes_v1 d WHERE d.id_venta=v.id_venta)
      AND NOT EXISTS(SELECT 1 FROM public.fin_ventas_desglose_comprobantes_v1 d WHERE d.id_venta=v.id_venta AND d.estado<>'CONCILIADO'))
    THEN 'CONCILIADA' ELSE 'PENDIENTE' END estado) f
  WHERE (f.estado IN ('CONCILIADA','RECHAZADA') OR (m.estado_revision IN ('PENDIENTE','APROBADO') AND sgi_finanzas_privado.fn_fin_venta_admite_revision_v1(v.id_venta) AND m.monto_pendiente_revision>0))
    AND (p_vista='TODOS' OR (p_vista='PENDIENTES' AND f.estado='PENDIENTE') OR (p_vista='CONCILIADAS' AND f.estado='CONCILIADA') OR (p_vista='RECHAZADAS' AND f.estado='RECHAZADA'))
    AND (p_proyecto IS NULL OR ip.id_proyecto=p_proyecto)
    AND (p_tipo='TODOS' OR m.tipo_abono=p_tipo)
    AND (p_metodo='TODOS' OR mp.codigo=p_metodo) AND (p_cuenta IS NULL OR m.id_cuenta_declarada=p_cuenta)
    AND (p_desde IS NULL OR (v.fecha_venta AT TIME ZONE 'America/Lima')::date>=p_desde)
    AND (p_hasta IS NULL OR (v.fecha_venta AT TIME ZONE 'America/Lima')::date<=p_hasta)
    AND (v_busqueda='' OR lower(v.codigo) LIKE '%'||v_busqueda||'%'
      OR lower(coalesce(con.codigo,'')) LIKE '%'||v_busqueda||'%'
      OR lower(l.codigo) LIKE '%'||v_busqueda||'%'
      OR lower(ip.nombre) LIKE '%'||v_busqueda||'%'
      OR lower(concat_ws(' ',cp.nombres,cp.apellido_paterno,cp.apellido_materno))
         LIKE '%'||v_busqueda||'%')
 ),
 pagina AS (
   SELECT * FROM base ORDER BY "idVenta" DESC
   LIMIT p_tamano OFFSET ((p_pagina-1)*p_tamano)
 )
 SELECT jsonb_build_object(
   'cuentasFiltro',sgi_finanzas_privado.fn_fin_catalogo_cuentas_v3(),'proyectos',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',pr.id_proyecto,'nombre',pr.nombre) ORDER BY pr.nombre,pr.id_proyecto),'[]'::jsonb) FROM public.inm_proyectos pr),
   'total',(SELECT count(*) FROM base),
   'montoPendiente',(SELECT coalesce(sum("montoPendiente"),0) FROM base),
   'porVerificar',(SELECT count(*) FROM base WHERE "estadoFinanciero"='PENDIENTE' AND "estadoRevision"='PENDIENTE'),
   'porConciliar',(SELECT count(*) FROM base WHERE "estadoFinanciero"='PENDIENTE' AND ("estadoRevision"='APROBADO' OR "comprobantesAprobados">0)),
   'pagina',p_pagina,
   'tamano',p_tamano,
   'paginas',greatest(1,ceil((SELECT count(*) FROM base)::numeric/p_tamano)::int),
   'items',(SELECT coalesce(jsonb_agg(to_jsonb(pg) ORDER BY pg."idVenta" DESC),'[]'::jsonb) FROM pagina pg),
   'requiereAprobacionYConciliacion',true
 ) INTO v_resultado;
 RETURN v_resultado;
END $function$;

CREATE OR REPLACE FUNCTION public.sp_fin_conciliar_cobro_venta_v1(p_actor bigint, p_venta bigint, p_cuenta bigint, p_fecha_operacion date, p_referencia character varying DEFAULT NULL::character varying, p_observaciones character varying DEFAULT NULL::character varying)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_m RECORD; v_comp RECORD; v_rev RECORD; v_cta RECORD;
 v_plan RECORD; v_plan_id BIGINT; v_tipo VARCHAR; v_codigo_categoria VARCHAR; v_metodo VARCHAR;
 v_est_pago INT;v_est_voucher INT;v_est_mov INT;v_categoria BIGINT;
 v_pago BIGINT;v_voucher BIGINT;v_mov BIGINT;v_credito NUMERIC:=0;
 v_ref TEXT:=nullif(btrim(p_referencia),'');
 v_codigo VARCHAR; v_aplicacion JSONB;
 v_inicial_previa numeric:=0; v_inicial_unificada boolean:=false;
BEGIN
 IF p_actor IS NULL OR NOT coalesce(
   public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),FALSE)
   OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),FALSE)
 THEN RAISE EXCEPTION 'DENEGADO|Se requieren permisos de edición de Finanzas.'; END IF;
 IF p_venta IS NULL OR p_venta<=0 OR p_cuenta IS NULL OR p_cuenta<=0
   OR p_fecha_operacion IS NULL OR p_fecha_operacion>(now() AT TIME ZONE 'America/Lima')::date
   OR p_fecha_operacion<DATE '2000-01-01'
   OR length(COALESCE(p_referencia,''))>100
   OR length(COALESCE(p_observaciones,''))>300
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Cuenta, fecha o referencia inválida.'; END IF;

 SELECT m.id_venta,m.id_usuario_registro,m.estado_revision,m.id_metodo_pago,
   m.monto_pendiente_revision,m.tipo_abono,m.numero_operacion,
   v.id_reserva,v.id_moneda,v.precio_venta,v.fecha_venta,
   ev.codigo AS estado_venta,mv.codigo AS modalidad
 INTO v_m
 FROM public.ven_ventas_medios_pago m
 JOIN public.ven_ventas v ON v.id_venta=m.id_venta
 JOIN public.cfg_estados_venta ev ON ev.id_estado_venta=v.id_estado_venta
 JOIN public.cfg_modalidades_venta mv ON mv.id_modalidad_venta=v.id_modalidad_venta
 WHERE m.id_venta=p_venta FOR UPDATE OF m;
 IF EXISTS(SELECT 1 FROM public.ven_ventas_medios_pago m WHERE m.id_venta=p_venta AND (m.id_cuenta_declarada IS DISTINCT FROM p_cuenta OR coalesce(m.fecha_operacion_declarada,(SELECT c.fecha_operacion FROM sgi_finanzas_privado.fin_iniciales_declaradas_venta_v2 x JOIN public.pag_cargas_voucher_inicial_v1 c USING(id_carga) WHERE x.id_venta=p_venta ORDER BY c.fecha_creacion DESC LIMIT 1)) IS DISTINCT FROM p_fecha_operacion OR nullif(lower(btrim(m.numero_operacion)),'') IS DISTINCT FROM nullif(lower(btrim(p_referencia)),''))) THEN RAISE EXCEPTION 'CUENTA_DECLARADA_DISTINTA|Los datos bancarios deben coincidir con el comprobante declarado; solicite subsanación.'; END IF;
 IF NOT FOUND OR v_m.estado_revision<>'APROBADO'
   OR NOT sgi_finanzas_privado.fn_fin_venta_admite_revision_v1(p_venta) OR v_m.monto_pendiente_revision<=0
   OR p_actor=v_m.id_usuario_registro THEN
   RAISE EXCEPTION 'COBRO_NO_APTO|Requiere evidencia aprobada y segregación de funciones.';
 END IF;

 SELECT * INTO v_rev
 FROM public.fin_revisiones_comprobantes_venta_v1 r
 WHERE r.id_venta=p_venta AND r.decision='APROBADO'
 FOR UPDATE;
 IF NOT FOUND OR v_rev.id_pago IS NOT NULL
 THEN RAISE EXCEPTION 'CONCILIACION_DUPLICADA|Revisión inexistente o ya contabilizada.'; END IF;

 SELECT c.* INTO v_comp FROM public.ven_ventas_comprobantes c
 WHERE c.id_venta=p_venta AND c.id_comprobante=v_rev.id_comprobante
 FOR UPDATE;
 IF NOT FOUND OR v_comp.estado_revision<>'APROBADO' OR (EXISTS(SELECT 1 FROM sgi_finanzas_privado.venta_subsanaciones_comerciales_v1 s WHERE s.id_venta=p_venta AND s.id_comprobante_resultado=v_rev.id_comprobante AND s.id_actor=p_actor AND s.finalizado_en IS NOT NULL))
   OR (SELECT COUNT(*) FROM public.ven_ventas_comprobantes WHERE id_venta=p_venta)<>1
   OR NOT EXISTS (
      SELECT 1 FROM storage.objects o
      WHERE o.bucket_id='vouchers-ventas-private' AND o.name=v_comp.clave_archivo
        AND o.archived_at IS NULL AND o.is_delete_marker=FALSE
        AND lower(COALESCE(o.metadata->>'mimetype',''))=v_comp.tipo_mime
        AND COALESCE((o.metadata->>'size')::BIGINT,0)=v_comp.tamanio_bytes
   )
 THEN RAISE EXCEPTION 'COMPROBANTE_NO_APTO|Evidencia aprobada no verificable o múltiple.'; END IF;

 SELECT c.id_cuenta_financiera,c.codigo AS codigo_cuenta,c.id_moneda,
   c.permite_ingresos,c.activo,c.fecha_cierre,t.codigo AS tipo
 INTO v_cta
 FROM public.fin_cuentas_financieras c
 JOIN public.cfg_tipos_cuenta_financiera t ON t.id_tipo_cuenta_financiera=c.id_tipo_cuenta_financiera
 WHERE c.id_cuenta_financiera=p_cuenta
 FOR UPDATE OF c;
 IF NOT FOUND OR NOT v_cta.activo OR NOT v_cta.permite_ingresos
   OR v_cta.fecha_cierre IS NOT NULL OR v_cta.id_moneda<>v_m.id_moneda
   OR v_cta.codigo_cuenta ILIKE 'DEMO-%'
 THEN RAISE EXCEPTION 'CUENTA_NO_APTA|Configure una cuenta receptora real y de la misma moneda.'; END IF;

 SELECT codigo INTO v_metodo FROM public.cfg_metodos_pago WHERE id_metodo_pago=v_m.id_metodo_pago AND activo;
 IF v_metodo IS NULL
   OR (v_metodo IN ('TRANSFERENCIA','DEPOSITO') AND v_cta.tipo<>'BANCO')
   OR (v_metodo='EFECTIVO' AND v_cta.tipo<>'CAJA')
   OR (v_metodo='YAPE_PLIN' AND v_cta.tipo<>'BILLETERA_DIGITAL')
   OR v_metodo='OTRO'
 THEN RAISE EXCEPTION 'METODO_INCOMPATIBLE|El tipo de cuenta no corresponde al medio de cobro.'; END IF;
 IF v_metodo<>'EFECTIVO' AND length(COALESCE(v_ref,''))<4
 THEN RAISE EXCEPTION 'REFERENCIA_OBLIGATORIA|Introduzca referencia bancaria verificada.'; END IF;
 -- Serializa referencias iguales entre operaciones diferentes: hasta tener cobros agrupados,
 -- no atribuir una misma transferencia a ventas múltiples.
 IF v_ref IS NOT NULL THEN
   PERFORM pg_advisory_xact_lock(hashtextextended(
      'FIN_VENTA:'||v_m.id_moneda::text||':'||lower(v_ref),0));
   IF EXISTS (
     SELECT 1 FROM public.pag_pagos p
     JOIN public.cfg_estados_pago e ON e.id_estado_pago=p.id_estado_pago
     WHERE p.id_moneda=v_m.id_moneda AND lower(btrim(COALESCE(p.numero_operacion,'')))=lower(v_ref)
       AND e.codigo='CONFIRMADO'
   ) THEN RAISE EXCEPTION 'REFERENCIA_DUPLICADA|Transferencia ya registrada en otra operación.'; END IF;
 END IF;

 -- Los pagos de separación acreditados son independientes de los nuevos cobros.
 IF v_m.modalidad='CONTADO' AND v_m.tipo_abono='CONTADO' THEN
   IF v_m.id_reserva IS NOT NULL THEN
     v_credito:=CASE WHEN v_m.estado_venta='PENDIENTE' THEN sgi_finanzas_privado.fn_fin_credito_previo_venta_v1(p_venta,v_m.id_reserva) ELSE public.fn_sep_credito_venta_confirmado_v1(p_venta,v_m.id_reserva) END;
     IF v_credito IS NULL THEN RAISE EXCEPTION 'SEPARACION_NO_CONCILIADA|Concilie primero el crédito de separación en una cuenta real.'; END IF;
   END IF;
   IF v_m.monto_pendiente_revision<>ROUND(v_m.precio_venta-v_credito,2)
   THEN RAISE EXCEPTION 'MONTO_INCONSISTENTE|Contado y separación no cuadran.'; END IF;
 ELSIF v_m.modalidad='FINANCIADA' AND v_m.tipo_abono='INICIAL' THEN
   IF v_m.estado_venta='PENDIENTE' AND sgi_finanzas_privado.fn_fin_credito_previo_venta_v1(p_venta,v_m.id_reserva) IS NULL
   THEN RAISE EXCEPTION 'SEPARACION_NO_CONCILIADA|Concilie primero la separación.'; END IF;
   SELECT pp.id_plan_pago,pp.monto_inicial,pp.id_moneda,pp.es_vigente
   INTO v_plan FROM public.pag_planes_pago pp
   WHERE pp.id_venta=p_venta AND pp.es_vigente FOR UPDATE;
   IF NOT FOUND THEN
      RAISE EXCEPTION 'INICIAL_INCONSISTENTE|Plan de financiamiento no encontrado.';
   END IF;
   v_plan_id:=v_plan.id_plan_pago;
   v_inicial_unificada:=v_m.estado_venta='CONTRATADA' AND EXISTS(SELECT 1 FROM sgi_finanzas_privado.fin_iniciales_declaradas_venta_v2 x WHERE x.id_venta=p_venta);
   IF v_inicial_unificada THEN
     SELECT coalesce(sum(a.monto_aplicado),0) INTO v_inicial_previa FROM public.pag_aplicaciones_pago a JOIN public.cfg_tipos_aplicacion_pago t USING(id_tipo_aplicacion_pago) JOIN public.pag_pagos p ON p.id_pago=a.id_pago AND p.id_plan_pago=v_plan_id AND p.id_venta=p_venta JOIN public.cfg_estados_pago e USING(id_estado_pago) WHERE a.id_plan_pago=v_plan_id AND a.id_cuota IS NULL AND a.activo AND t.codigo='INICIAL' AND e.codigo='CONFIRMADO';
   END IF;
   IF NOT v_plan.es_vigente OR v_plan.id_moneda<>v_m.id_moneda
     OR v_plan.monto_inicial-v_inicial_previa<>v_m.monto_pendiente_revision
   THEN RAISE EXCEPTION 'INICIAL_INCONSISTENTE|El plan y la inicial no cuadran.'; END IF;
   IF NOT v_inicial_unificada AND (EXISTS (
     SELECT 1 FROM public.pag_cargas_voucher_inicial_v1 c
     WHERE c.id_venta=p_venta AND c.id_pago IS NOT NULL
   ) OR EXISTS (
     SELECT 1 FROM public.pag_aplicaciones_pago a
     JOIN public.cfg_tipos_aplicacion_pago t ON t.id_tipo_aplicacion_pago=a.id_tipo_aplicacion_pago
     WHERE a.id_plan_pago=v_plan.id_plan_pago AND a.activo AND t.codigo='INICIAL'
   )) THEN RAISE EXCEPTION 'INICIAL_DUPLICADA|Ya hay pagos de inicial por otra vía.'; END IF;
 ELSE
   RAISE EXCEPTION 'MODALIDAD_INCONSISTENTE|Tipo de abono no corresponde con la venta.';
 END IF;

 IF EXISTS (
   SELECT 1 FROM public.pag_pagos p JOIN public.cfg_estados_pago e ON e.id_estado_pago=p.id_estado_pago
   WHERE p.id_venta=p_venta AND p.id_reserva IS NULL AND e.codigo<>'ANULADO'
     AND NOT EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota c WHERE c.id_pago=p.id_pago)
 ) THEN
   RAISE EXCEPTION 'PAGO_PREEXISTENTE|Existe cobro no relacionado a cuotas. Conciliar manualmente.';
 END IF;

 v_codigo_categoria:=CASE WHEN v_m.tipo_abono='CONTADO'
   THEN 'INGRESO_VENTA_LOTE' ELSE 'INGRESO_INICIAL_VENTA' END;
 SELECT cat.id_categoria INTO v_categoria FROM public.fin_categorias cat
 JOIN public.cfg_tipos_movimiento_financiero t ON t.id_tipo_movimiento_financiero=cat.id_tipo_movimiento_financiero
 WHERE cat.codigo=v_codigo_categoria AND cat.activo AND t.codigo='INGRESO';
 IF v_categoria IS NULL THEN RAISE EXCEPTION 'CATEGORIA_NO_APTA|Categoría de ingreso inexistente.'; END IF;
 SELECT id_estado_pago INTO STRICT v_est_pago FROM public.cfg_estados_pago WHERE codigo='CONFIRMADO' AND activo;
 SELECT id_estado_voucher INTO STRICT v_est_voucher FROM public.cfg_estados_voucher WHERE codigo='APROBADO' AND activo;
 SELECT id_estado_movimiento_financiero INTO STRICT v_est_mov
   FROM public.cfg_estados_movimiento_financiero WHERE codigo='CONFIRMADO' AND activo;

 v_codigo:='PAG-VTA-'||p_venta;
 INSERT INTO public.pag_pagos(
   id_reserva,id_venta,id_plan_pago,id_estado_pago,id_metodo_pago,id_moneda,
   codigo,monto,fecha_operacion,numero_operacion,observaciones,id_usuario_registro,
   id_usuario_confirmacion,fecha_confirmacion
 ) VALUES(
   NULL,p_venta,v_plan_id,
   v_est_pago,v_m.id_metodo_pago,v_m.id_moneda,
   v_codigo,v_m.monto_pendiente_revision,
   (p_fecha_operacion::TIMESTAMP AT TIME ZONE 'America/Lima'),v_ref,
   left(COALESCE(p_observaciones,'Cobro de venta validado por Finanzas'),255),
   v_m.id_usuario_registro,p_actor,now()
 ) RETURNING id_pago INTO v_pago;

 INSERT INTO public.pag_vouchers(
   id_pago,id_estado_voucher,codigo,numero_version,nombre_archivo_original,
   clave_archivo,tipo_mime,tamanio_bytes,fecha_carga,id_usuario_carga,
   fecha_validacion,id_usuario_validacion,observaciones_validacion,activo
 ) VALUES(
   v_pago,v_est_voucher,'VOU-VTA-'||p_venta,1,v_comp.nombre_archivo,
   v_comp.clave_archivo,v_comp.tipo_mime,v_comp.tamanio_bytes,v_comp.fecha_carga,
   v_m.id_usuario_registro,now(),p_actor,
   'Comprobante original revisado bajo expediente de venta '||p_venta,TRUE
 ) RETURNING id_voucher INTO v_voucher;

 INSERT INTO public.fin_movimientos(
   id_categoria,id_cuenta_financiera,id_estado_movimiento_financiero,id_pago,
   codigo,monto,fecha_movimiento,numero_operacion,concepto,descripcion,
   id_usuario_registro,id_usuario_confirmacion,fecha_confirmacion
 ) VALUES(
   v_categoria,p_cuenta,v_est_mov,v_pago,
   'FIN-VTA-'||p_venta,v_m.monto_pendiente_revision,
   (p_fecha_operacion::TIMESTAMP AT TIME ZONE 'America/Lima'),v_ref,
   CASE WHEN v_m.tipo_abono='INICIAL' THEN 'Inicial de lote ' ELSE 'Venta de lote ' END||p_venta,
   left(COALESCE(p_observaciones,'Conciliación de pago aprobado'),500),
   p_actor,p_actor,now()
 ) RETURNING id_movimiento INTO v_mov;

 IF v_m.tipo_abono='INICIAL' THEN
   IF v_m.estado_venta='PENDIENTE' THEN
     v_aplicacion:=sgi_finanzas_privado.sp_fin_aplicar_inicial_precontrato_v1(
     p_actor,gen_random_uuid(),v_pago,'INICIAL',NULL,
     v_m.monto_pendiente_revision,'Aplicación de inicial aprobada y conciliada');
   ELSE
     v_aplicacion:=public.sp_fin_aplicar_pago_confirmado_v1(
     p_actor,gen_random_uuid(),v_pago,'INICIAL',NULL,
     v_m.monto_pendiente_revision,'Aplicación de inicial aprobada y conciliada');
   END IF;
 END IF;

 UPDATE public.fin_revisiones_comprobantes_venta_v1 SET
   id_pago=v_pago,id_movimiento=v_mov,
   id_usuario_conciliacion=p_actor,fecha_conciliacion=now()
 WHERE id_revision=v_rev.id_revision;

 RETURN jsonb_build_object('estado','CONCILIADO','idVenta',p_venta,
   'idPago',v_pago,'idVoucher',v_voucher,'idMovimiento',v_mov,
   'idAplicacionInicial',v_aplicacion->'idAplicacion','monto',v_m.monto_pendiente_revision,
   'codigoCategoria',v_codigo_categoria);
END $function$;

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_confirmar_financiamiento_v1(p_actor bigint, p_voucher bigint, p_cuenta bigint, p_observaciones character varying)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE r record; cuenta_receptora record; a jsonb; decision jsonb; v_categoria bigint; v_estado int;
 v_mov bigint; v_monto_aplicado numeric; v_tipo varchar; v_cuota bigint; v_plan bigint;
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false)
 OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),false)
 THEN RAISE EXCEPTION 'DENEGADO|Se requiere finance.view y finance.edit.'; END IF;
 IF p_voucher IS NULL OR p_voucher<=0 OR p_cuenta IS NULL OR p_cuenta<=0
 OR length(coalesce(p_observaciones,''))>500 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Cuenta y comprobante obligatorios.'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.pag_vouchers v JOIN public.pag_pagos p USING(id_pago) WHERE v.id_voucher=p_voucher AND p.id_cuenta_declarada=p_cuenta) THEN RAISE EXCEPTION 'CUENTA_DECLARADA_DISTINTA|Falta cuenta declarada o no coincide.'; END IF;
 IF EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_cobros_cuotas_grupos_v2 g JOIN public.pag_cargas_voucher_cuota carga USING(id_carga) WHERE carga.id_voucher=p_voucher) THEN RETURN sgi_finanzas_privado.sp_fin_decidir_cobro_cuotas_v2(p_actor,p_voucher,true,NULL,p_observaciones,p_cuenta); END IF;
 SELECT p.id_plan_pago INTO v_plan FROM public.pag_vouchers v JOIN public.pag_pagos p USING(id_pago)
 WHERE v.id_voucher=p_voucher AND v.activo AND p.id_reserva IS NULL;
 IF v_plan IS NULL THEN RAISE EXCEPTION 'PAGO_NO_DISPONIBLE|Pago sin plan.'; END IF;
 -- Mismo orden de bloqueos que los procedimientos de revisión e imputación.
 PERFORM 1 FROM public.pag_planes_pago WHERE id_plan_pago=v_plan FOR UPDATE;
 SELECT cc.id_cuota INTO v_cuota FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=p_voucher;
 IF v_cuota IS NOT NULL THEN v_tipo:='CUOTA';
 ELSIF EXISTS(SELECT 1 FROM public.pag_cargas_voucher_inicial_v1 ci WHERE ci.id_voucher=p_voucher)
 THEN v_tipo:='INICIAL';
 ELSE RAISE EXCEPTION 'DESTINO_INVALIDO|Comprobante sin destino autorizado.'; END IF;
 IF v_cuota IS NOT NULL THEN PERFORM 1 FROM public.pag_cuotas WHERE id_cuota=v_cuota AND id_plan_pago=v_plan FOR UPDATE; END IF;
 -- Los procedimientos existentes verifican archivo, segregación, saldo, contrato y auditoría.
 decision:=public.sp_finanzas_revisar_voucher_financiamiento_v2(p_actor,p_voucher,true,NULL::varchar,p_observaciones);
 SELECT p.*,mp.codigo metodo INTO STRICT r FROM public.pag_pagos p JOIN public.cfg_metodos_pago mp USING(id_metodo_pago)
 WHERE p.id_pago=(decision->>'idPago')::bigint AND p.id_plan_pago=v_plan FOR UPDATE OF p;
 IF r.id_cuenta_declarada IS NOT NULL AND r.id_cuenta_declarada IS DISTINCT FROM p_cuenta THEN RAISE EXCEPTION 'CUENTA_DECLARADA_DISTINTA|La cuenta debe coincidir con la declarada.'; END IF;
 SELECT cf.id_moneda,cf.activo,cf.permite_ingresos,cf.fecha_cierre,cf.codigo,t.codigo tipo INTO cuenta_receptora
 FROM public.fin_cuentas_financieras cf JOIN public.cfg_tipos_cuenta_financiera t USING(id_tipo_cuenta_financiera)
 WHERE cf.id_cuenta_financiera=p_cuenta FOR UPDATE OF cf;
 IF NOT FOUND OR cuenta_receptora.activo IS DISTINCT FROM true OR cuenta_receptora.permite_ingresos IS DISTINCT FROM true
 OR cuenta_receptora.fecha_cierre IS NOT NULL OR cuenta_receptora.codigo ILIKE 'DEMO-%' OR cuenta_receptora.id_moneda IS DISTINCT FROM r.id_moneda
 OR NOT ((r.metodo IN ('TRANSFERENCIA','DEPOSITO') AND cuenta_receptora.tipo='BANCO')
 OR (r.metodo='EFECTIVO' AND cuenta_receptora.tipo='CAJA') OR (r.metodo='YAPE_PLIN' AND cuenta_receptora.tipo='BILLETERA_DIGITAL'))
 THEN RAISE EXCEPTION 'CUENTA_NO_APTA|Cuenta real, activa, moneda y medio compatibles obligatorios.'; END IF;
 SELECT cat.id_categoria INTO STRICT v_categoria FROM public.fin_categorias cat
 JOIN public.cfg_tipos_movimiento_financiero t USING(id_tipo_movimiento_financiero)
 WHERE cat.activo AND t.codigo='INGRESO' AND cat.codigo=CASE WHEN v_tipo='CUOTA' THEN 'INGRESO_CUOTA_VENTA' ELSE 'INGRESO_INICIAL_VENTA' END;
 SELECT id_estado_movimiento_financiero INTO STRICT v_estado FROM public.cfg_estados_movimiento_financiero WHERE codigo='CONFIRMADO' AND activo;
 SELECT coalesce(sum(monto_aplicado),0) INTO v_monto_aplicado FROM public.pag_aplicaciones_pago WHERE id_pago=r.id_pago AND activo;
 SELECT id_movimiento INTO v_mov FROM public.fin_movimientos WHERE id_pago=r.id_pago;
 IF v_mov IS NOT NULL OR v_monto_aplicado<>0 OR (decision->>'reutilizado')::boolean THEN
   IF v_monto_aplicado=r.monto AND v_mov IS NOT NULL AND EXISTS(
     SELECT 1 FROM public.fin_movimientos fm WHERE fm.id_movimiento=v_mov AND fm.id_cuenta_financiera=p_cuenta
     AND fm.id_categoria=v_categoria AND fm.id_estado_movimiento_financiero=v_estado AND fm.monto=r.monto)
     AND EXISTS(SELECT 1 FROM public.pag_imputaciones_operaciones_v1 op JOIN public.pag_aplicaciones_pago ap USING(id_aplicacion_pago)
       WHERE op.id_pago=r.id_pago AND op.id_solicitud=md5('fin-auto-v1:'||r.id_pago::text)::uuid AND ap.activo)
   THEN RETURN decision||jsonb_build_object('saldoAplicado',r.monto,'resolucionAutomatica',true,'idMovimiento',v_mov,'reutilizado',true); END IF;
   RAISE EXCEPTION 'CONCILIACION_CONFLICTO|Pago previamente procesado o revertido. Revisar incidencia.';
 END IF;
 a:=public.sp_fin_aplicar_pago_confirmado_v1(p_actor,md5('fin-auto-v1:'||r.id_pago::text)::uuid,r.id_pago,v_tipo,v_cuota,r.monto,'Aplicación automática al confirmar ingreso');
 IF (a->>'activo')::boolean IS DISTINCT FROM true OR (a->>'montoAplicado')::numeric IS DISTINCT FROM r.monto
 THEN RAISE EXCEPTION 'APLICACION_INCOMPLETA|No se pudo aplicar el importe completo.'; END IF;
 INSERT INTO public.fin_movimientos(id_categoria,id_cuenta_financiera,id_estado_movimiento_financiero,id_pago,codigo,monto,fecha_movimiento,numero_operacion,concepto,descripcion,id_usuario_registro,id_usuario_confirmacion,fecha_confirmacion)
 VALUES(v_categoria,p_cuenta,v_estado,r.id_pago,'FIN-PAG-'||r.id_pago::text,r.monto,r.fecha_operacion,r.numero_operacion,
 left('Ingreso por '||lower(v_tipo)||' - '||r.codigo,180),'Confirmación financiera y aplicación automática',p_actor,p_actor,now())
 RETURNING id_movimiento INTO v_mov;
 RETURN decision||jsonb_build_object('saldoAplicado',r.monto,'resolucionAutomatica',true,'idMovimiento',v_mov,'idAplicacion',a->'idAplicacion');
END $function$;

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_confirmar_separacion_v1(p_actor bigint, p_voucher bigint, p_cuenta bigint, p_observaciones text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE r record;c record;decision jsonb;mov jsonb;cat bigint;
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false)
 OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),false)
 THEN RAISE EXCEPTION 'DENEGADO|Se requiere finance.view y finance.edit.'; END IF;
 IF p_voucher IS NULL OR p_voucher<=0 OR p_cuenta IS NULL OR p_cuenta<=0 OR length(coalesce(p_observaciones,''))>500
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Cuenta y comprobante obligatorios.'; END IF;
 -- El procedimiento anterior bloquea lote/reserva/pago/voucher en el orden establecido,
 -- mantiene las reglas de reservas múltiples y nunca reactiva una reserva vencida.
 decision:=public.sp_finanzas_revisar_voucher_separacion_v1(p_actor,p_voucher,true,NULL,p_observaciones);
 SELECT p.id_pago,p.id_moneda,p.id_usuario_registro,v.id_usuario_carga,v.activo,
 v.clave_archivo,v.tipo_mime,v.tamanio_bytes,mp.codigo metodo INTO STRICT r
 FROM public.pag_vouchers v JOIN public.pag_pagos p USING(id_pago)
 JOIN public.cfg_metodos_pago mp USING(id_metodo_pago)
 WHERE v.id_voucher=p_voucher AND p.id_reserva IS NOT NULL FOR UPDATE OF p,v;
 IF NOT r.activo OR p_actor IN(r.id_usuario_registro,r.id_usuario_carga)
 THEN RAISE EXCEPTION 'AUTOAPROBACION_DENEGADA|Revisor debe ser diferente del registrador.'; END IF;
 IF NOT EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='vouchers-separacion-private'
  AND o.name=r.clave_archivo AND o.archived_at IS NULL AND o.is_delete_marker=false
  AND lower(coalesce(o.metadata->>'mimetype',''))=r.tipo_mime
  AND coalesce((o.metadata->>'size')::bigint,0)=r.tamanio_bytes AND r.tamanio_bytes BETWEEN 1 AND 5242880)
 THEN RAISE EXCEPTION 'ARCHIVO_NO_EXISTE|Comprobante privado no verificable.'; END IF;
 SELECT cf.id_moneda,cf.activo,cf.permite_ingresos,cf.fecha_cierre,cf.codigo,t.codigo tipo INTO c
 FROM public.fin_cuentas_financieras cf JOIN public.cfg_tipos_cuenta_financiera t USING(id_tipo_cuenta_financiera)
 WHERE cf.id_cuenta_financiera=p_cuenta FOR UPDATE OF cf;
 IF NOT FOUND OR c.activo IS DISTINCT FROM true OR c.permite_ingresos IS DISTINCT FROM true OR c.fecha_cierre IS NOT NULL
 OR c.codigo ILIKE 'DEMO-%' OR c.id_moneda IS DISTINCT FROM r.id_moneda
 OR NOT ((r.metodo IN ('TRANSFERENCIA','DEPOSITO') AND c.tipo='BANCO') OR (r.metodo='EFECTIVO' AND c.tipo='CAJA') OR (r.metodo='YAPE_PLIN' AND c.tipo='BILLETERA_DIGITAL'))
 THEN RAISE EXCEPTION 'CUENTA_NO_APTA|Selecciona una cuenta real compatible.'; END IF;
 SELECT id_categoria INTO STRICT cat FROM public.fin_categorias WHERE codigo='INGRESO_SEPARACION_LOTE' AND activo;
 IF NOT EXISTS(SELECT 1 FROM public.pag_pagos p WHERE p.id_pago=r.id_pago AND p.id_cuenta_declarada=p_cuenta) THEN RAISE EXCEPTION 'CUENTA_NO_APTA|La cuenta verificada debe coincidir con la declarada.'; END IF;
 mov:=public.sp_finanzas_conciliar_pago_confirmado_v1(p_actor,r.id_pago,p_cuenta,cat);
 IF (mov->>'success')::boolean IS DISTINCT FROM true THEN RAISE EXCEPTION 'CONCILIACION_INCOMPLETA|No se registró el ingreso.'; END IF;
 RETURN decision||jsonb_build_object('success',true,'idMovimiento',mov->'idMovimiento','conciliado',true,'message','Cobro de separación confirmado y conciliado. Se conserva la vigencia comercial correspondiente.');
END $function$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_crm_preparar_subsanacion_venta_v3(bigint,bigint,uuid,varchar,varchar,bigint,varchar,bigint,date) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_crm_preparar_subsanacion_venta_v3(bigint,bigint,uuid,varchar,varchar,bigint,varchar,bigint,date) TO sigi_app_user,sgi_backend_user;
COMMIT;
