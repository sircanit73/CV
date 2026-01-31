import re

# Ruta del archivo de configuración
CONFIG_FILE = "config/project_values.config"

# Archivos a actualizar
FILES_TO_UPDATE = [
    "docs/05-capex-breakdown.md",
    # Agregar aquí más archivos relacionados
]

def read_config():
    """Lee los valores clave del archivo de configuración."""
    values = {}
    with open(CONFIG_FILE, "r", encoding="utf-8") as file:
        for line in file:
            if line.strip() and not line.startswith("#"):
                key, value = line.split(":", 1)
                values[key.strip()] = value.strip()
    return values

def update_file(file_path, values):
    """Actualiza los valores clave en un archivo dado."""
    with open(file_path, "r", encoding="utf-8") as file:
        content = file.read()

    # Actualizar los valores en el archivo
    for key, value in values.items():
        if key == "CAPEX_TOTAL":
            pattern = r"(?<=\*\*Total CAPEX Año 1\*\*:\s).*"
            content = re.sub(pattern, value, content)
        elif key == "CAPEX_TOTAL_IVA":
            pattern = r"(?<=\*\*Total CAPEX Año 1 \+ IVA \(21%\)\*\*:\s).*"
            content = re.sub(pattern, value, content)
        else:
            pattern = rf"(?<={key}: ).*"
            content = re.sub(pattern, value, content)

    with open(file_path, "w", encoding="utf-8") as file:
        file.write(content)

def main():
    """Lee los valores del archivo de configuración y actualiza los documentos relacionados."""
    values = read_config()
    for file_path in FILES_TO_UPDATE:
        update_file(file_path, values)

if __name__ == "__main__":
    main()