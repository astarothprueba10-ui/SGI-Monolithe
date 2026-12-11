
import React, { useEffect, useState } from 'react';
import { toast } from 'sonner';
import { Modal } from '../ui/Modal';
import {ContractFields,contractEnd,emptyContract} from './ContractFields';
import {validateContract} from './contractPolicy';
import {WorkerCompensationFields} from './WorkerCompensationFields';
import {condicionInicial,prepararCondicion} from './workerCompensationPolicy';
import { Input, Select, FieldLabel } from '../ui/Field';
import { Button } from '../ui/Button';
import { coreService } from '../../services/coreService';
import { useWorkerIdentity } from '../../hooks/useWorkerIdentity';
import { ApiError } from '../../lib/apiClient';
import { formatPersonName } from '../../lib/personName';
import { GeoLocationSelector, type GeoLocationValue } from '../geo/GeoLocationSelector';
import type { CatalogosTrabajadorResponse } from '../../types/workers';
import { usePeruToday } from '../../hooks/usePeruToday';
import { normalizeEmailAddress } from '../../lib/emailAddress';
import {
  filterNewWorkerPhone, getNewWorkerDocumentTypes, isNewWorkerDocumentAllowed,
  validateNewWorkerPhone, validateNewWorkerStartDate
} from '../../lib/newWorkerPolicy';
import { getPeruTodayDateString } from './workerDateUtils';
import {
  createInitialWorkerForm as estadoInicial,
  esTipoSoloNumerico,
  filtrarCaracteresDocumento,
  filtrarCaracteresNombre,
  validarCorreo,
  validarDocumento,
  validarNombreCampo,
  type WorkerFormErrors as FormErrors,
  type WorkerFormKey as FormKey,
  type WorkerFormState as FormState,
  type WorkerTouchedFields as TouchedFields
} from './workerForm';

interface NewWorkerModalProps {
  open: boolean;
  onClose: () => void;
  onSuccess: () => void;
}

function FieldError({ mensaje }: { mensaje?: string }) {
  if (!mensaje) return null;
  return <p className="mt-1 text-xs text-rose-600">{mensaje}</p>;
}

function validarUbicacion(form: FormState, errores: FormErrors): void {
  if (!form.idPais || !form.pais.trim()) errores.pais = 'El pais es obligatorio.';
  if (!form.idDepartamento || !form.departamento.trim()) {
    errores.departamento = 'El departamento es obligatorio.';
  }
  if (!form.idProvincia || !form.provincia.trim()) {
    errores.provincia = 'La provincia es obligatoria.';
  }
  if (!form.idDistrito || !form.distrito.trim()) {
    errores.distrito = 'El distrito es obligatorio.';
  }
}

function validarDocumentoAlta(
  form: FormState,
  catalogos: CatalogosTrabajadorResponse,
  errores: FormErrors
): void {
  const tipo = catalogos.tiposDocumento.find((t) => String(t.idTipoDocumento) === form.idTipoDocumento);
  if (!form.idTipoDocumento) errores.idTipoDocumento = 'Selecciona el tipo de documento.';
  if (form.idTipoDocumento && (!tipo || !isNewWorkerDocumentAllowed(tipo))) {
    errores.idTipoDocumento = 'Selecciona DNI o carné de extranjería.';
  }
  const errDoc = validarDocumento(form.numeroDocumento, tipo);
  if (errDoc) errores.numeroDocumento = errDoc;
}

function validarSeccionPersonal(
  form: FormState,
  catalogos: CatalogosTrabajadorResponse,
  errores: FormErrors
): void {
  validarDocumentoAlta(form, catalogos, errores);
  const errNom = validarNombreCampo(form.nombres, 'Los nombres', true);
  if (errNom) errores.nombres = errNom;
  const errPat = validarNombreCampo(form.apellidoPaterno, 'El apellido paterno', false);
  if (errPat) errores.apellidoPaterno = errPat;
  const errMat = validarNombreCampo(form.apellidoMaterno, 'El apellido materno', false);
  if (errMat) errores.apellidoMaterno = errMat;
  const errCorreo = validarCorreo(form.correoElectronico);
  if (errCorreo) errores.correoElectronico = errCorreo;
  const errTel = validateNewWorkerPhone(form.telefono);
  if (errTel) errores.telefono = errTel;
  if (!form.direccion.trim()) errores.direccion = 'La direccion es obligatoria.';
  validarUbicacion(form, errores);
}

function validarSeccionLaboral(form: FormState, errores: FormErrors): void {
  if (!form.idArea) errores.idArea = 'Selecciona un area.';
  if (!form.idCargo) errores.idCargo = 'Selecciona un cargo.';
  if (!form.idTipoVinculoLaboral) {
    errores.idTipoVinculoLaboral = 'Selecciona el tipo de vinculo laboral.';
  }
  const errorFecha = validateNewWorkerStartDate(form.fechaIngreso);
  if (errorFecha) errores.fechaIngreso = errorFecha;
  if (form.fechaNacimiento) {
    const hoy = getPeruTodayDateString();
    if (form.fechaNacimiento > hoy) {
      errores.fechaNacimiento = 'La fecha de nacimiento no puede ser futura.';
    }
  }
}

function validar(
  form: FormState,
  catalogos: CatalogosTrabajadorResponse
): FormErrors {
  const errores: FormErrors = {};
  validarSeccionPersonal(form, catalogos, errores);
  validarSeccionLaboral(form, errores);
  return errores;
}

// Mensaje de error legible segun el codigo HTTP / mensaje del backend
function mensajeDeError(err: unknown): string {
  if (err instanceof ApiError) {
    if (err.status === 409) {
      return `Conflicto de datos: ${err.message}`;
    }
    if (err.status === 403) {
      return 'No tienes permiso para registrar trabajadores.';
    }
    return err.message || `Error ${err.status} al registrar el trabajador.`;
  }
  if (err instanceof Error) {
    return err.message;
  }
  return 'Ocurrio un error inesperado al registrar el trabajador.';
}

export function NewWorkerModal({
  open,
  onClose,
  onSuccess
}: NewWorkerModalProps) {

  const [catalogos, setCatalogos] =
    useState<CatalogosTrabajadorResponse | null>(null);

  const [loadingCatalogos, setLoadingCatalogos] = useState(false);
  const [errorCatalogos, setErrorCatalogos] = useState<string | null>(null);

  const [form, setForm] = useState<FormState>(estadoInicial());
  const [contract,setContract]=useState(emptyContract);
  const [condicion,setCondicion]=useState(condicionInicial);
  const [errores, setErrores] = useState<FormErrors>({});
  const [touched, setTouched] = useState<TouchedFields>({});
  const [submitting, setSubmitting] = useState(false);
  const hoy = usePeruToday(open);

  // Cargar catalogos al abrir
  useEffect(() => {
    if (!open) return;

    let activo = true;

    async function cargarCatalogos() {
      setLoadingCatalogos(true);
      setErrorCatalogos(null);

      try {
        const resultado = await coreService.getWorkerCatalogs();
        if (activo) {
          setCatalogos(resultado);
        }
      } catch (err) {
        if (activo) {
          setErrorCatalogos(
            err instanceof Error
              ? err.message
              : 'No se pudieron cargar los catalogos.'
          );
        }
      } finally {
        if (activo) {
          setLoadingCatalogos(false);
        }
      }
    }

    void cargarCatalogos();

    return () => {
      activo = false;
    };
  }, [open]);

  // Al abrir, preseleccionar hoy en Perú; una fecha futura requiere elección explícita.
  useEffect(() => {
    if (open) setForm(current => current.fechaIngreso ? current : {...current, fechaIngreso:getPeruTodayDateString()});
  }, [open]);

  // Limpiar formulario al cerrar
  useEffect(() => {
    if (!open) {
      setContract(emptyContract());
      setCondicion(condicionInicial());
      setForm(estadoInicial());
      setErrores({});
      setTouched({});
    }
  }, [open]);

  const tipoDocSeleccionado = catalogos?.tiposDocumento.find(
    (t) => String(t.idTipoDocumento) === form.idTipoDocumento
  );

  const { personaIdentificada, personaConfirmada, buscandoPersona, errorIdentificacion, infoIdentificacion,
    buscarPersonaPorDocumento, limpiarIdentificacion, confirmarPersona, cancelarSeleccionPersona
  } = useWorkerIdentity(open, form, tipoDocSeleccionado, setForm, setErrores);
  const camposPersonaBloqueados = personaIdentificada !== null && personaConfirmada === personaIdentificada.idPersona;

  const cargosDisponibles =
    catalogos?.cargos.filter(
      (c) => String(c.idArea) === form.idArea
    ) ?? [];

  // Setter con validacion opcional inmediata
  function actualizarCampo<K extends FormKey>(
    key: K,
    valor: FormState[K],
    errorInmediato?: string | undefined
  ) {
    setForm((prev) => ({ ...prev, [key]: valor }));
    if (touched[key] || errorInmediato !== undefined) {
      setErrores((prev) => ({ ...prev, [key]: errorInmediato }));
    }
  }

  function marcarTocado(key: FormKey, errorBlur?: string | undefined) {
    setTouched((prev) => ({ ...prev, [key]: true }));
    setErrores((prev) => ({ ...prev, [key]: errorBlur }));
  }

  function handleTipoDocumentoChange(valor: string) {
    limpiarIdentificacion();
    setForm((prev) => ({ ...prev, idTipoDocumento: valor, numeroDocumento: '' }));
    setErrores((prev) => ({
      ...prev,
      idTipoDocumento: valor ? undefined : 'Selecciona el tipo de documento.',
      numeroDocumento: undefined
    }));
    setTouched((prev) => ({ ...prev, numeroDocumento: false }));
  }

  function handleNumeroDocumentoChange(raw: string) {
    limpiarIdentificacion();
    if (!tipoDocSeleccionado) return;
    const soloNum = esTipoSoloNumerico(tipoDocSeleccionado);
    const filtrado = filtrarCaracteresDocumento(raw, soloNum);
    actualizarCampo(
      'numeroDocumento', filtrado,
      touched.numeroDocumento ? validarDocumento(filtrado, tipoDocSeleccionado) : undefined
    );
  }

  function handleNombreChange(
    key: 'nombres' | 'apellidoPaterno' | 'apellidoMaterno',
    raw: string
  ) {
    const filtrado = filtrarCaracteresNombre(raw);
    const esNom = key === 'nombres';
    const etiqueta = esNom ? 'Los nombres' : 'El apellido';
    actualizarCampo(
      key, filtrado,
      touched[key] ? validarNombreCampo(filtrado, etiqueta, esNom) : undefined
    );
  }

  function handleNombreBlur(key: 'nombres' | 'apellidoPaterno' | 'apellidoMaterno') {
    const value = formatPersonName(form[key]);
    actualizarCampo(key, value);
    marcarTocado(key, validarNombreCampo(value, key === 'nombres' ? 'Los nombres' : 'El apellido', key === 'nombres'));
  }

  function handleAreaChange(valor: string) {
    setForm((prev) => ({ ...prev, idArea: valor, idCargo: '' }));
    setErrores((prev) => ({
      ...prev,
      idArea: valor ? undefined : 'Selecciona un area.',
      idCargo: undefined
    }));
  }

  function handleGeoChange(geo: GeoLocationValue) {
    setForm((prev) => ({
      ...prev,
      idPais: geo.idPais ?? null,
      pais: geo.pais ?? '',
      idDepartamento: geo.idDepartamento ?? null,
      codigoDepartamento: geo.codigoDepartamento ?? '',
      departamento: geo.departamento ?? '',
      idProvincia: geo.idProvincia ?? null,
      codigoProvincia: geo.codigoProvincia ?? '',
      provincia: geo.provincia ?? '',
      idDistrito: geo.idDistrito ?? null,
      codigoDistrito: geo.codigoDistrito ?? '',
      distrito: geo.distrito ?? ''
    }));
    setErrores((prev) => ({
      ...prev,
      pais: geo.idPais ? undefined : prev.pais,
      departamento: geo.idDepartamento ? undefined : prev.departamento,
      provincia: geo.idProvincia ? undefined : prev.provincia,
      distrito: geo.idDistrito ? undefined : prev.distrito
    }));
  }

  function handleGeoBlur(field: 'pais' | 'departamento' | 'provincia' | 'distrito') {
    setTouched((prev) => ({ ...prev, [field]: true }));
    const errMap: Record<string, string | undefined> = {
      pais: !form.idPais ? 'El pais es obligatorio.' : undefined,
      departamento: !form.idDepartamento ? 'El departamento es obligatorio.' : undefined,
      provincia: !form.idProvincia ? 'La provincia es obligatoria.' : undefined,
      distrito: !form.idDistrito ? 'El distrito es obligatorio.' : undefined
    };
    setErrores((prev) => ({ ...prev, [field]: errMap[field] }));
  }

  const cargoActual=catalogos?.cargos.find(c=>String(c.idCargo)===form.idCargo);
  const vinculoActual=catalogos?.tiposVinculoLaboral.find(c=>String(c.idTipoVinculoLaboral)===form.idTipoVinculoLaboral);
  const esAsesor=cargoActual?.codigo==='ASESOR_INMOBILIARIO';
  const esServicio=vinculoActual?.codigo==='SERVICIOS';
  const esPracticas=vinculoActual?.codigo==='PRACTICAS';
  useEffect(()=>{setCondicion(condicionInicial());},[form.idCargo,form.idTipoVinculoLaboral]);
  function construirPayloadTrabajador(condicionEconomica:unknown): Record<string, unknown> {
    const esPersonaConfirmadaValida =
      personaIdentificada !== null &&
      personaConfirmada !== null &&
      personaConfirmada === personaIdentificada.idPersona;

    return {
      informacionPersonal: {
        ...(esPersonaConfirmadaValida
          ? { idPersona: personaConfirmada }
          : {}),
        idTipoDocumento: Number(form.idTipoDocumento),
        numeroDocumento: form.numeroDocumento.trim(),
        nombres: formatPersonName(form.nombres),
        apellidoPaterno: formatPersonName(form.apellidoPaterno) || null,
        apellidoMaterno: formatPersonName(form.apellidoMaterno) || null,
        fechaNacimiento: form.fechaNacimiento || null,
        correoElectronico: normalizeEmailAddress(form.correoElectronico),
        telefono: form.telefono.trim() || null,
        direccion: form.direccion.trim(),
        referencia: form.referencia.trim() || null,
        departamento: form.departamento.trim(),
        provincia: form.provincia.trim(),
        distrito: form.distrito.trim()
      },
      condicionEconomica,
      contratoLaboral:{modalidad:contract.modalidad,fechaFin:contractEnd(contract,form.fechaIngreso),motivo:contract.motivo.trim()||'Contratación inicial'},
      informacionLaboral: {
        idCargo: Number(form.idCargo),
        idHorario: !esServicio&&form.idHorario ? Number(form.idHorario) : null,
        idTipoVinculoLaboral: Number(form.idTipoVinculoLaboral),
        fechaIngreso: form.fechaIngreso,
        observaciones: form.observaciones.trim() || null
      }
    };
  }

  async function handleSubmit(e: React.FormEvent) {
    e.preventDefault();
    if (!catalogos) return;

    if (buscandoPersona) {
      toast.error('Hay una búsqueda de persona en curso. Espera a que termine.');
      return;
    }

    if (
      personaIdentificada &&
      personaConfirmada !== personaIdentificada.idPersona
    ) {
      toast.error(
        'Debes confirmar la persona encontrada antes de registrar al trabajador.'
      );
      return;
    }

    if (errorIdentificacion) {
      toast.error(
        'Corrige el problema con la identificación del documento antes de registrar.'
      );
      return;
    }

    const todosTocados: TouchedFields = {};
    (Object.keys(estadoInicial()) as FormKey[]).forEach((k) => { todosTocados[k] = true; });
    setTouched(todosTocados);
    const nuevosErrores = validar(form, catalogos);
    setErrores(nuevosErrores);
    if (Object.keys(nuevosErrores).length > 0) {
      toast.error('Revisa los campos antes de continuar.');
      return;
    }

    if(!contract.modalidad){toast.error('Selecciona la modalidad contractual.');return;}
    const contractError=validateContract({modalidad:contract.modalidad,fechaInicio:form.fechaIngreso,fechaFin:contractEnd(contract,form.fechaIngreso),motivo:contract.motivo.trim()||'Contratación inicial'},form.fechaIngreso,getPeruTodayDateString());
    if(contractError){toast.error(contractError);return;}
    const preparada=prepararCondicion(condicion,esAsesor,esServicio,form.idHorario);
    if('error' in preparada){toast.error(preparada.error);return;}
    setSubmitting(true);
    try {
      await coreService.createWorker(construirPayloadTrabajador(preparada.payload));
      toast.success('Trabajador registrado', {
        description: 'El trabajador fue registrado correctamente.'
      });
      limpiarIdentificacion();
      setForm(estadoInicial());
      setErrores({});
      setTouched({});
      onClose();
      onSuccess();
    } catch (err) {
      const msg = mensajeDeError(err);
      const esConflicto = err instanceof ApiError && err.status === 409;
      toast.error(
        esConflicto ? 'Conflicto al registrar el trabajador' : 'No se pudo registrar el trabajador',
        { description: msg }
      );
    } finally {
      setSubmitting(false);
    }
  }

  const soloNumDoc = esTipoSoloNumerico(tipoDocSeleccionado);
  const docMaxLength = tipoDocSeleccionado?.longitudMaxima ?? undefined;
  const docInputMode: React.InputHTMLAttributes<HTMLInputElement>['inputMode'] =
    soloNumDoc ? 'numeric' : 'text';

  function handleModalClose() {
    if (submitting) return;
    onClose();
  }

  return (
    <Modal
      open={open}
      onClose={handleModalClose}
      title="Nuevo trabajador"
      description="Completa la informacion personal y laboral del trabajador."
      width="max-w-3xl"
      footer={
        <div className="flex items-center justify-end gap-2">
          <Button
            variant="secondary"
            onClick={onClose}
            disabled={submitting}
          >
            Cancelar
          </Button>
          <Button
            variant="primary"
            onClick={handleSubmit}
            disabled={
              submitting ||
              loadingCatalogos ||
              Boolean(errorCatalogos) ||
              buscandoPersona ||
              Boolean(errorIdentificacion) ||
              (personaIdentificada !== null && personaConfirmada !== personaIdentificada.idPersona)
            }
          >
            {submitting ? 'Guardando...' : 'Guardar trabajador'}
          </Button>
        </div>
      }
    >
      {loadingCatalogos ? (
        <p className="py-8 text-center text-brand-500">
          Cargando catalogos...
        </p>
      ) : errorCatalogos ? (
        <p className="py-6 text-center text-rose-700">
          {errorCatalogos}
        </p>
      ) : catalogos ? (
        <form onSubmit={handleSubmit} className="space-y-6">

          {/* SECCION: Informacion personal                     */}
          <section>
            <h3 className="mb-4 border-b border-brand-100 pb-2 text-sm font-semibold text-brand-900">
              Informacion personal
            </h3>

            <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">

              {/* Tipo de documento */}
              <div>
                <FieldLabel htmlFor="idTipoDocumento">
                  Tipo de documento *
                </FieldLabel>
                <Select
                  id="idTipoDocumento"
                  value={form.idTipoDocumento}
                  onChange={(e) => handleTipoDocumentoChange(e.target.value)}
                  onBlur={() =>
                    marcarTocado(
                      'idTipoDocumento',
                      !form.idTipoDocumento ? 'Selecciona el tipo de documento.' : undefined
                    )
                  }
                  disabled={submitting}
                >
                  <option value="">Seleccionar tipo</option>
                  {getNewWorkerDocumentTypes(catalogos.tiposDocumento).map((tipo) => (
                    <option key={tipo.idTipoDocumento} value={tipo.idTipoDocumento}>
                      {tipo.nombre}
                    </option>
                  ))}
                </Select>
                <FieldError mensaje={errores.idTipoDocumento} />
              </div>

              {/* Numero de documento */}
              <div>
                <FieldLabel htmlFor="numeroDocumento">
                  Numero de documento *
                  {docMaxLength && (
                    <span className="ml-1 font-normal text-brand-400">
                      (max. {docMaxLength})
                    </span>
                  )}
                </FieldLabel>
                <Input
                  id="numeroDocumento"
                  value={form.numeroDocumento}
                  onChange={(e) => handleNumeroDocumentoChange(e.target.value)}
                  onBlur={() =>
                    marcarTocado(
                      'numeroDocumento',
                      validarDocumento(form.numeroDocumento, tipoDocSeleccionado)
                    )
                  }
                  placeholder={
                    tipoDocSeleccionado
                      ? tipoDocSeleccionado.soloNumerico
                        ? 'Solo digitos numericos'
                        : 'Letras y numeros'
                      : 'Selecciona el tipo primero'
                  }
                  autoComplete="off"
                  disabled={submitting || !form.idTipoDocumento}
                  maxLength={docMaxLength}
                  inputMode={docInputMode}
                />
                <FieldError mensaje={errores.numeroDocumento} />

                <div className="mt-2">
                  <Button
                    type="button"
                    variant="secondary"
                    size="sm"
                    onClick={() => void buscarPersonaPorDocumento()}
                    disabled={
                      submitting ||
                      buscandoPersona ||
                      !tipoDocSeleccionado ||
                      Boolean(validarDocumento(form.numeroDocumento, tipoDocSeleccionado))
                    }
                  >
                    {buscandoPersona ? 'Buscando persona...' : 'Buscar persona'}
                  </Button>
                </div>

                {infoIdentificacion && (
                  <p className="mt-2 text-xs font-medium text-emerald-700">
                    {infoIdentificacion}
                  </p>
                )}

                {errorIdentificacion && (
                  <p className="mt-2 text-xs font-medium text-rose-700">
                    {errorIdentificacion}
                  </p>
                )}
              </div>


              {/* Confirmación de persona existente */}
              {personaIdentificada && (
                <div className="sm:col-span-2 rounded-lg border border-blue-200 bg-blue-50 p-4">
                  <div className="flex items-center justify-between">
                    <h4 className="text-sm font-semibold text-blue-900">
                      Persona encontrada en el sistema
                    </h4>
                    {personaConfirmada === personaIdentificada.idPersona && (
                      <span className="inline-flex items-center rounded-full bg-emerald-100 px-2.5 py-0.5 text-xs font-medium text-emerald-800">
                        Confirmada
                      </span>
                    )}
                  </div>

                  <p className="mt-2 text-sm text-blue-900">
                    <strong>Nombre completo:</strong>{' '}
                    {[
                      personaIdentificada.nombres,
                      personaIdentificada.apellidoPaterno,
                      personaIdentificada.apellidoMaterno
                    ].filter(Boolean).join(' ')}
                  </p>

                  <p className="mt-1 text-sm text-blue-800">
                    <strong>Fecha de nacimiento:</strong>{' '}
                    {personaIdentificada.fechaNacimiento || 'No registrada'}
                  </p>

                  <p className="mt-1 text-sm text-blue-800">
                    <strong>Documento:</strong>{' '}
                    {personaIdentificada.documentoVerificado
                      ? 'Verificado en el sistema'
                      : 'Pendiente de verificación'}
                  </p>

                  {personaConfirmada === personaIdentificada.idPersona ? (
                    <div className="mt-3 flex items-center justify-between gap-2 border-t border-blue-200 pt-3">
                      <p className="text-sm font-semibold text-emerald-700">
                        Persona seleccionada para el expediente laboral.
                      </p>
                      <Button
                        type="button"
                        variant="secondary"
                        size="sm"
                        disabled={submitting}
                        onClick={cancelarSeleccionPersona}
                      >
                        Cancelar selección
                      </Button>
                    </div>
                  ) : (
                    <div className="mt-3 flex items-center gap-2 border-t border-blue-200 pt-3">
                      <Button
                        type="button"
                        variant="primary"
                        size="sm"
                        disabled={submitting || buscandoPersona}
                        onClick={confirmarPersona}
                      >
                        Confirmar esta persona
                      </Button>
                    </div>
                  )}

                  <p className="mt-3 text-xs text-blue-700">
                    Confirma únicamente si los datos corresponden a la persona
                    que deseas registrar. Esta acción no verifica oficialmente
                    su identidad ni modifica sus datos.
                  </p>
                </div>
              )}

              {/* Nombres */}
              <div>
                <FieldLabel htmlFor="nombres">Nombres *</FieldLabel>
                <Input
                  id="nombres"
                  value={form.nombres}
                  onChange={(e) => handleNombreChange('nombres', e.target.value)}
                  onBlur={() => handleNombreBlur('nombres')}
                  placeholder="Nombres completos"
                  disabled={submitting || camposPersonaBloqueados}
                />
                <FieldError mensaje={errores.nombres} />
              </div>

              {/* Apellido paterno */}
              <div>
                <FieldLabel htmlFor="apellidoPaterno">
                  Apellido paterno
                </FieldLabel>
                <Input
                  id="apellidoPaterno"
                  value={form.apellidoPaterno}
                  onChange={(e) => handleNombreChange('apellidoPaterno', e.target.value)}
                  onBlur={() => handleNombreBlur('apellidoPaterno')}
                  placeholder="Apellido paterno"
                  disabled={submitting || camposPersonaBloqueados}
                />
                <FieldError mensaje={errores.apellidoPaterno} />
              </div>

              {/* Apellido materno */}
              <div>
                <FieldLabel htmlFor="apellidoMaterno">
                  Apellido materno
                </FieldLabel>
                <Input
                  id="apellidoMaterno"
                  value={form.apellidoMaterno}
                  onChange={(e) => handleNombreChange('apellidoMaterno', e.target.value)}
                  onBlur={() => handleNombreBlur('apellidoMaterno')}
                  placeholder="Apellido materno"
                  disabled={submitting || camposPersonaBloqueados}
                />
                <FieldError mensaje={errores.apellidoMaterno} />
              </div>

              {/* Fecha de nacimiento */}
              <div>
                <FieldLabel htmlFor="fechaNacimiento">Fecha de nacimiento</FieldLabel>
                <Input
                  id="fechaNacimiento"
                  type="date"
                  value={form.fechaNacimiento}
                  onChange={(e) => {
                    const v = e.target.value;
                    actualizarCampo(
                      'fechaNacimiento', v,
                      v && v > hoy ? 'La fecha de nacimiento no puede ser futura.' : undefined
                    );
                  }}
                  onBlur={() =>
                    marcarTocado(
                      'fechaNacimiento',
                      form.fechaNacimiento && form.fechaNacimiento > hoy
                        ? 'La fecha de nacimiento no puede ser futura.'
                        : undefined
                    )
                  }
                  max={hoy}
                  disabled={submitting || camposPersonaBloqueados}
                />
                <FieldError mensaje={errores.fechaNacimiento} />
              </div>

              {/* Correo electronico */}
              <div>
                <FieldLabel htmlFor="correoElectronico">Correo electronico</FieldLabel>
                <Input
                  id="correoElectronico"
                  type="text"
                  inputMode="email"
                  maxLength={254}
                  value={form.correoElectronico}
                  onChange={(e) => {
                    const v = e.target.value;
                    actualizarCampo(
                      'correoElectronico', v,
                      touched.correoElectronico ? validarCorreo(v) : undefined
                    );
                  }}
                  onBlur={() =>
                    marcarTocado('correoElectronico', validarCorreo(form.correoElectronico))
                  }
                  placeholder="persona@correo.com"
                  autoComplete="email"
                  disabled={
                    submitting ||
                    (camposPersonaBloqueados &&
                      Boolean(personaIdentificada?.correoElectronico))
                  }
                />
                {!touched.correoElectronico && form.correoElectronico && (
                  <p className="mt-1 text-[11px] text-brand-400">
                    Ejemplo: persona@empresa.pe
                  </p>
                )}
                <FieldError mensaje={errores.correoElectronico} />
              </div>

              {/* Telefono celular */}
              <div>
                <FieldLabel htmlFor="telefono">Telefono</FieldLabel>
                <Input
                  id="telefono"
                  type="tel"
                  inputMode="numeric"
                  maxLength={9}
                  value={form.telefono}
                  onChange={(e) => {
                    const telefono = filterNewWorkerPhone(e.target.value);
                    actualizarCampo(
                      'telefono', telefono,
                      touched.telefono ? validateNewWorkerPhone(telefono) : undefined
                    );
                  }}
                  onBlur={() => marcarTocado('telefono', validateNewWorkerPhone(form.telefono))}
                  placeholder="Ej: 987654321"
                  autoComplete="tel"
                  aria-describedby="telefono-ayuda"
                  aria-invalid={Boolean(errores.telefono)}
                  disabled={submitting}
                />
                <p id="telefono-ayuda" className="mt-1 text-[11px] text-brand-400">
                  9 dígitos y debe comenzar con 9.
                </p>
                <FieldError mensaje={errores.telefono} />
              </div>

              {/* Direccion — 2 columnas */}
              <div className="sm:col-span-2">
                <FieldLabel htmlFor="direccion">Direccion *</FieldLabel>
                <Input
                  id="direccion"
                  value={form.direccion}
                  onChange={(e) => actualizarCampo(
                    'direccion', e.target.value,
                    touched.direccion && !e.target.value.trim()
                      ? 'La direccion es obligatoria.' : undefined
                  )}
                  onBlur={() =>
                    marcarTocado(
                      'direccion',
                      !form.direccion.trim() ? 'La direccion es obligatoria.' : undefined
                    )
                  }
                  placeholder="Direccion de domicilio"
                  autoComplete="street-address"
                  disabled={submitting}
                />
                <FieldError mensaje={errores.direccion} />
              </div>

              {/* Referencia — 2 columnas */}
              <div className="sm:col-span-2">
                <FieldLabel htmlFor="referencia">Referencia del domicilio</FieldLabel>
                <Input
                  id="referencia"
                  value={form.referencia}
                  onChange={(e) => actualizarCampo('referencia', e.target.value)}
                  placeholder="Referencia para ubicar el domicilio"
                  disabled={submitting}
                />
              </div>

              {/* Selector geografico oficial */}
              <div className="sm:col-span-2">
                <GeoLocationSelector
                  value={{
                    idPais: form.idPais,
                    pais: form.pais,
                    idDepartamento: form.idDepartamento,
                    codigoDepartamento: form.codigoDepartamento,
                    departamento: form.departamento,
                    idProvincia: form.idProvincia,
                    codigoProvincia: form.codigoProvincia,
                    provincia: form.provincia,
                    idDistrito: form.idDistrito,
                    codigoDistrito: form.codigoDistrito,
                    distrito: form.distrito
                  }}
                  onChange={handleGeoChange}
                  disabled={submitting}
                  errors={{
                    pais: touched.pais ? errores.pais : undefined,
                    departamento: touched.departamento ? errores.departamento : undefined,
                    provincia: touched.provincia ? errores.provincia : undefined,
                    distrito: touched.distrito ? errores.distrito : undefined
                  }}
                  onBlurField={handleGeoBlur}
                />
              </div>

            </div>
          </section>

          {/* Informacion laboral */}
          <section>
            <h3 className="mb-4 border-b border-brand-100 pb-2 text-sm font-semibold text-brand-900">
              Informacion laboral
            </h3>

            <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">

              {/* Area */}
              <div>
                <FieldLabel htmlFor="idArea">Area *</FieldLabel>
                <Select
                  id="idArea"
                  value={form.idArea}
                  onChange={(e) => handleAreaChange(e.target.value)}
                  onBlur={() =>
                    marcarTocado('idArea', !form.idArea ? 'Selecciona un area.' : undefined)
                  }
                  disabled={submitting}
                >
                  <option value="">Seleccionar area</option>
                  {catalogos.areas.map((area) => (
                    <option key={area.idArea} value={area.idArea}>
                      {area.nombre}
                    </option>
                  ))}
                </Select>
                <FieldError mensaje={errores.idArea} />
              </div>

              {/* Cargo */}
              <div>
                <FieldLabel htmlFor="idCargo">Cargo *</FieldLabel>
                <Select
                  id="idCargo"
                  value={form.idCargo}
                  onChange={(e) => actualizarCampo(
                    'idCargo', e.target.value,
                    touched.idCargo && !e.target.value ? 'Selecciona un cargo.' : undefined
                  )}
                  onBlur={() =>
                    marcarTocado('idCargo', !form.idCargo ? 'Selecciona un cargo.' : undefined)
                  }
                  disabled={submitting || !form.idArea}
                >
                  <option value="">
                    {form.idArea ? 'Seleccionar cargo' : 'Selecciona un area primero'}
                  </option>
                  {cargosDisponibles.map((cargo) => (
                    <option key={cargo.idCargo} value={cargo.idCargo}>
                      {cargo.nombre}
                    </option>
                  ))}
                </Select>
                <FieldError mensaje={errores.idCargo} />
              </div>

              {/* Tipo de vinculo laboral */}
              <div>
                <FieldLabel htmlFor="idTipoVinculoLaboral">
                  Tipo de vinculo laboral *
                </FieldLabel>
                <Select
                  id="idTipoVinculoLaboral"
                  value={form.idTipoVinculoLaboral}
                  onChange={(e) => actualizarCampo(
                    'idTipoVinculoLaboral', e.target.value,
                    touched.idTipoVinculoLaboral && !e.target.value
                      ? 'Selecciona el tipo de vinculo laboral.' : undefined
                  )}
                  onBlur={() =>
                    marcarTocado(
                      'idTipoVinculoLaboral',
                      !form.idTipoVinculoLaboral
                        ? 'Selecciona el tipo de vinculo laboral.' : undefined
                    )
                  }
                  disabled={submitting}
                >
                  <option value="">Seleccionar vinculo</option>
                  {catalogos.tiposVinculoLaboral.map((v) => (
                    <option key={v.idTipoVinculoLaboral} value={v.idTipoVinculoLaboral}>
                      {v.nombre}
                    </option>
                  ))}
                </Select>
                <FieldError mensaje={errores.idTipoVinculoLaboral} />
              </div>

              {/* Horario */}
              <div>
                <FieldLabel htmlFor="idHorario">Horario laboral</FieldLabel>
                <Select
                  id="idHorario"
                  value={esServicio?'':form.idHorario}
                  onChange={(e) => actualizarCampo('idHorario', e.target.value)}
                  disabled={submitting || esServicio || catalogos.horarios.length === 0}
                >
                  <option value="">
                    {esServicio?'No aplica':catalogos.horarios.length === 0 ? 'Sin asignar' : 'Seleccionar horario'}
                  </option>
                  {catalogos.horarios.map((h) => (
                    <option key={h.idHorario} value={h.idHorario}>
                      {h.nombre}
                    </option>
                  ))}
                </Select>
                {catalogos.horarios.length === 0 && (
                  <p className="mt-1 text-[11px] text-brand-400">
                    No hay horarios configurados. Se registrara sin horario.
                  </p>
                )}
              </div>

              {/* Fecha de ingreso */}
              <div>
                <FieldLabel htmlFor="fechaIngreso">Fecha de ingreso *</FieldLabel>
                <Input
                  id="fechaIngreso"
                  type="date"
                  min={hoy}
                  max="9999-12-31"
                  required
                  aria-invalid={Boolean(errores.fechaIngreso)}
                  aria-describedby="fechaIngreso-ayuda"
                  value={form.fechaIngreso}
                  onChange={(e) => actualizarCampo(
                    'fechaIngreso', e.target.value,
                    validateNewWorkerStartDate(e.target.value)
                  )}
                  onBlur={() =>
                    marcarTocado(
                      'fechaIngreso',
                      validateNewWorkerStartDate(form.fechaIngreso)
                    )
                  }
                  disabled={submitting}
                />
                <p id="fechaIngreso-ayuda" className="mt-1 text-xs text-brand-400">
                  Fecha actual de Perú: {hoy.split('-').reverse().join('/')}. Selecciona hoy para habilitar el acceso desde hoy.
                </p>
                {form.fechaIngreso>hoy&&<p className="mt-1 text-xs text-amber-700">Ingreso futuro: no podrá crearse ni activarse su cuenta hasta la fecha de inicio del contrato.</p>}
                <FieldError mensaje={errores.fechaIngreso} />
              </div>

              <div className="sm:col-span-2"><ContractFields value={contract} onChange={setContract} start={form.fechaIngreso} today={hoy} busy={submitting} initial/></div>
              {cargoActual&&vinculoActual&&<div className="sm:col-span-2"><WorkerCompensationFields value={condicion} onChange={setCondicion} asesor={esAsesor} servicios={esServicio} practicas={esPracticas} busy={submitting}/></div>}
              {/* Observaciones — 2 columnas */}
              <div className="sm:col-span-2">
                <FieldLabel htmlFor="observaciones">Observaciones</FieldLabel>
                <textarea
                  id="observaciones"
                  value={form.observaciones}
                  onChange={(e) => actualizarCampo('observaciones', e.target.value)}
                  placeholder="Observaciones adicionales (opcional)"
                  disabled={submitting}
                  rows={3}
                  className="h-auto w-full resize-none rounded-md border border-brand-200 bg-white px-3 py-2 text-[13px] text-brand-800 placeholder:text-brand-300 transition-colors duration-150 ease-smooth hover:border-brand-300 focus:border-brand-500 focus:outline-none"
                />
              </div>

            </div>
          </section>

        </form>
      ) : null}
    </Modal>
  );
}
