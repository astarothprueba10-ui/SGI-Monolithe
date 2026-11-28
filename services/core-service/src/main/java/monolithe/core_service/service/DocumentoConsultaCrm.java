package monolithe.core_service.service;

import monolithe.core_service.exception.ReglaNegocioException;
import java.util.Map;

/** Formatos admitidos por el registro y la consulta de identidad del CRM. */
public final class DocumentoConsultaCrm {
    private static final Map<String, String> FORMATOS = Map.of(
            "DNI", "[0-9]{8}", "RUC", "[0-9]{11}", "CE", "[0-9]{9,12}", "PASAPORTE", "[A-Z0-9]{6,20}");
    private static final int[] PESOS_RUC = {5, 4, 3, 2, 7, 6, 5, 4, 3, 2};

    private DocumentoConsultaCrm() {
    }

    /** Rechaza tipos desconocidos y números incompletos antes de consultar servicios. */
    public static void validar(String tipo, String numero) {
        String formato = tipo == null ? null : FORMATOS.get(tipo);
        if (formato == null || numero == null || !numero.matches(formato)) {
            throw new ReglaNegocioException("Selecciona un tipo y número de documento válidos para consultar.");
        }
    }

    /** Verifica el prefijo y el dígito de control exigidos para consultar un RUC externo. */
    public static boolean rucConsultable(String numero) {
        if (numero == null || !numero.matches("(10|15|16|17|20)[0-9]{9}")) return false;
        int suma = 0;
        for (int indice = 0; indice < PESOS_RUC.length; indice++) {
            suma += (numero.charAt(indice) - '0') * PESOS_RUC[indice];
        }
        return (11 - suma % 11) % 10 == numero.charAt(10) - '0';
    }
}
