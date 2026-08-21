/*
 * MacGameBridge GPTK 4 D3D11 compatibility shim.
 *
 * YuanShen's Unity 2017.4 startup probes multisample support through
 * ID3D11Device::CheckMultisampleQualityLevels. GPTK 4.0 beta 2 crashes in
 * that COM call. This proxy preserves Wine's version.dll exports and changes
 * only the affected capability query, conservatively reporting MSAA disabled.
 *
 * Copyright 2026 MacGameBridge contributors. MIT licensed; see LICENSE.
 */
#define COBJMACROS
#define USE_WS_PREFIX
#include <windows.h>
#include <d3d11.h>

typedef FARPROC (WINAPI *GetProcAddressProc)(HMODULE, LPCSTR);
typedef HRESULT (WINAPI *D3D11CreateDeviceProc)(
    IDXGIAdapter *, D3D_DRIVER_TYPE, HMODULE, UINT,
    const D3D_FEATURE_LEVEL *, UINT, UINT,
    ID3D11Device **, D3D_FEATURE_LEVEL *, ID3D11DeviceContext **);
typedef HRESULT (WINAPI *D3D11CreateDeviceAndSwapChainProc)(
    IDXGIAdapter *, D3D_DRIVER_TYPE, HMODULE, UINT,
    const D3D_FEATURE_LEVEL *, UINT, UINT, const DXGI_SWAP_CHAIN_DESC *,
    IDXGISwapChain **, ID3D11Device **, D3D_FEATURE_LEVEL *,
    ID3D11DeviceContext **);

static GetProcAddressProc real_get_proc_address;
static D3D11CreateDeviceProc real_create_device;
static D3D11CreateDeviceAndSwapChainProc real_create_device_and_swap_chain;
static HMODULE real_version_module;
static void *patched_device_vtable[43];
static LONG device_vtable_ready;

static BOOL strings_equal(const char *left, const char *right)
{
    while (*left && *right && *left == *right) {
        ++left;
        ++right;
    }
    return *left == *right;
}

static HRESULT WINAPI conservative_msaa_query(
    ID3D11Device *device,
    DXGI_FORMAT format,
    UINT sample_count,
    UINT *quality_levels)
{
    (void)device;
    (void)format;
    if (!quality_levels) return E_INVALIDARG;
    *quality_levels = sample_count == 1 ? 1 : 0;
    return S_OK;
}

static void patch_device(ID3D11Device *device)
{
    void ***object;
    void **vtable;
    UINT index;

    if (!device) return;
    object = (void ***)device;
    vtable = *object;
    if (InterlockedCompareExchange(&device_vtable_ready, 1, 0) == 0) {
        for (index = 0; index < 43; ++index) {
            patched_device_vtable[index] = vtable[index];
        }
        patched_device_vtable[30] = (void *)conservative_msaa_query;
        InterlockedExchange(&device_vtable_ready, 2);
    } else {
        while (InterlockedCompareExchange(&device_vtable_ready, 2, 2) != 2) {
            Sleep(0);
        }
    }
    *object = patched_device_vtable;
    OutputDebugStringA("MGB_D3D11_HOOK patched CheckMultisampleQualityLevels\n");
}

static HRESULT WINAPI hooked_create_device(
    IDXGIAdapter *adapter,
    D3D_DRIVER_TYPE driver_type,
    HMODULE software,
    UINT flags,
    const D3D_FEATURE_LEVEL *feature_levels,
    UINT feature_level_count,
    UINT sdk_version,
    ID3D11Device **device,
    D3D_FEATURE_LEVEL *selected_feature_level,
    ID3D11DeviceContext **immediate_context)
{
    HRESULT result = real_create_device(
        adapter, driver_type, software, flags, feature_levels,
        feature_level_count, sdk_version, device, selected_feature_level,
        immediate_context);
    if (SUCCEEDED(result) && device) patch_device(*device);
    return result;
}

static HRESULT WINAPI hooked_create_device_and_swap_chain(
    IDXGIAdapter *adapter,
    D3D_DRIVER_TYPE driver_type,
    HMODULE software,
    UINT flags,
    const D3D_FEATURE_LEVEL *feature_levels,
    UINT feature_level_count,
    UINT sdk_version,
    const DXGI_SWAP_CHAIN_DESC *swap_chain_desc,
    IDXGISwapChain **swap_chain,
    ID3D11Device **device,
    D3D_FEATURE_LEVEL *selected_feature_level,
    ID3D11DeviceContext **immediate_context)
{
    HRESULT result = real_create_device_and_swap_chain(
        adapter, driver_type, software, flags, feature_levels,
        feature_level_count, sdk_version, swap_chain_desc, swap_chain,
        device, selected_feature_level, immediate_context);
    if (SUCCEEDED(result) && device) patch_device(*device);
    return result;
}

static FARPROC WINAPI hooked_get_proc_address(HMODULE module, LPCSTR name)
{
    FARPROC result = real_get_proc_address(module, name);
    if (!name) return result;
    if (strings_equal(name, "D3D11CreateDevice")) {
        real_create_device = (D3D11CreateDeviceProc)result;
        OutputDebugStringA("MGB_D3D11_HOOK intercepted D3D11CreateDevice\n");
        return (FARPROC)hooked_create_device;
    }
    if (strings_equal(name, "D3D11CreateDeviceAndSwapChain")) {
        real_create_device_and_swap_chain = (D3D11CreateDeviceAndSwapChainProc)result;
        OutputDebugStringA("MGB_D3D11_HOOK intercepted D3D11CreateDeviceAndSwapChain\n");
        return (FARPROC)hooked_create_device_and_swap_chain;
    }
    return result;
}

static BOOL patch_main_module_iat(void)
{
    BYTE *base = (BYTE *)GetModuleHandleW(NULL);
    IMAGE_DOS_HEADER *dos;
    IMAGE_NT_HEADERS64 *nt;
    IMAGE_IMPORT_DESCRIPTOR *descriptor;
    DWORD old_protection;

    if (!base) return FALSE;
    dos = (IMAGE_DOS_HEADER *)base;
    if (dos->e_magic != IMAGE_DOS_SIGNATURE) return FALSE;
    nt = (IMAGE_NT_HEADERS64 *)(base + dos->e_lfanew);
    if (nt->Signature != IMAGE_NT_SIGNATURE) return FALSE;
    if (!nt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_IMPORT].VirtualAddress) {
        return FALSE;
    }
    descriptor = (IMAGE_IMPORT_DESCRIPTOR *)(base +
        nt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_IMPORT].VirtualAddress);
    for (; descriptor->Name; ++descriptor) {
        IMAGE_THUNK_DATA64 *names;
        IMAGE_THUNK_DATA64 *imports;
        if (!descriptor->OriginalFirstThunk) continue;
        names = (IMAGE_THUNK_DATA64 *)(base + descriptor->OriginalFirstThunk);
        imports = (IMAGE_THUNK_DATA64 *)(base + descriptor->FirstThunk);
        for (; names->u1.AddressOfData; ++names, ++imports) {
            IMAGE_IMPORT_BY_NAME *import_name;
            if (IMAGE_SNAP_BY_ORDINAL64(names->u1.Ordinal)) continue;
            import_name = (IMAGE_IMPORT_BY_NAME *)(base + names->u1.AddressOfData);
            if (!strings_equal((const char *)import_name->Name, "GetProcAddress")) continue;
            real_get_proc_address = (GetProcAddressProc)(ULONG_PTR)imports->u1.Function;
            if (!VirtualProtect(
                    &imports->u1.Function, sizeof(imports->u1.Function),
                    PAGE_READWRITE, &old_protection)) {
                return FALSE;
            }
            imports->u1.Function = (ULONGLONG)(ULONG_PTR)hooked_get_proc_address;
            VirtualProtect(
                &imports->u1.Function, sizeof(imports->u1.Function),
                old_protection, &old_protection);
            OutputDebugStringA("MGB_D3D11_HOOK installed GetProcAddress IAT hook\n");
            return TRUE;
        }
    }
    return FALSE;
}

static FARPROC version_export(const char *name)
{
    if (!real_version_module) {
        real_version_module = LoadLibraryW(L"C:\\windows\\system32\\versi0n.dll");
        if (!real_version_module) {
            OutputDebugStringA("MGB_D3D11_HOOK failed to load versi0n.dll\n");
            return NULL;
        }
    }
    return GetProcAddress(real_version_module, name);
}

__declspec(dllexport) DWORD WINAPI GetFileVersionInfoSizeA(
    LPCSTR filename,
    LPDWORD handle)
{
    typedef DWORD (WINAPI *Proc)(LPCSTR, LPDWORD);
    Proc proc = (Proc)version_export("GetFileVersionInfoSizeA");
    return proc ? proc(filename, handle) : 0;
}

__declspec(dllexport) DWORD WINAPI GetFileVersionInfoSizeW(
    LPCWSTR filename,
    LPDWORD handle)
{
    typedef DWORD (WINAPI *Proc)(LPCWSTR, LPDWORD);
    Proc proc = (Proc)version_export("GetFileVersionInfoSizeW");
    return proc ? proc(filename, handle) : 0;
}

__declspec(dllexport) BOOL WINAPI GetFileVersionInfoA(
    LPCSTR filename,
    DWORD handle,
    DWORD length,
    LPVOID data)
{
    typedef BOOL (WINAPI *Proc)(LPCSTR, DWORD, DWORD, LPVOID);
    Proc proc = (Proc)version_export("GetFileVersionInfoA");
    return proc ? proc(filename, handle, length, data) : FALSE;
}

__declspec(dllexport) BOOL WINAPI GetFileVersionInfoW(
    LPCWSTR filename,
    DWORD handle,
    DWORD length,
    LPVOID data)
{
    typedef BOOL (WINAPI *Proc)(LPCWSTR, DWORD, DWORD, LPVOID);
    Proc proc = (Proc)version_export("GetFileVersionInfoW");
    return proc ? proc(filename, handle, length, data) : FALSE;
}

__declspec(dllexport) BOOL WINAPI VerQueryValueA(
    LPCVOID block,
    LPCSTR sub_block,
    LPVOID *buffer,
    PUINT length)
{
    typedef BOOL (WINAPI *Proc)(LPCVOID, LPCSTR, LPVOID *, PUINT);
    Proc proc = (Proc)version_export("VerQueryValueA");
    return proc ? proc(block, sub_block, buffer, length) : FALSE;
}

__declspec(dllexport) BOOL WINAPI VerQueryValueW(
    LPCVOID block,
    LPCWSTR sub_block,
    LPVOID *buffer,
    PUINT length)
{
    typedef BOOL (WINAPI *Proc)(LPCVOID, LPCWSTR, LPVOID *, PUINT);
    Proc proc = (Proc)version_export("VerQueryValueW");
    return proc ? proc(block, sub_block, buffer, length) : FALSE;
}

__declspec(dllexport) DWORD WINAPI GetFileVersionInfoSizeExA(
    DWORD flags,
    LPCSTR filename,
    LPDWORD handle)
{
    typedef DWORD (WINAPI *Proc)(DWORD, LPCSTR, LPDWORD);
    Proc proc = (Proc)version_export("GetFileVersionInfoSizeExA");
    return proc ? proc(flags, filename, handle) : 0;
}

__declspec(dllexport) DWORD WINAPI GetFileVersionInfoSizeExW(
    DWORD flags,
    LPCWSTR filename,
    LPDWORD handle)
{
    typedef DWORD (WINAPI *Proc)(DWORD, LPCWSTR, LPDWORD);
    Proc proc = (Proc)version_export("GetFileVersionInfoSizeExW");
    return proc ? proc(flags, filename, handle) : 0;
}

__declspec(dllexport) BOOL WINAPI GetFileVersionInfoExA(
    DWORD flags,
    LPCSTR filename,
    DWORD handle,
    DWORD length,
    LPVOID data)
{
    typedef BOOL (WINAPI *Proc)(DWORD, LPCSTR, DWORD, DWORD, LPVOID);
    Proc proc = (Proc)version_export("GetFileVersionInfoExA");
    return proc ? proc(flags, filename, handle, length, data) : FALSE;
}

__declspec(dllexport) BOOL WINAPI GetFileVersionInfoExW(
    DWORD flags,
    LPCWSTR filename,
    DWORD handle,
    DWORD length,
    LPVOID data)
{
    typedef BOOL (WINAPI *Proc)(DWORD, LPCWSTR, DWORD, DWORD, LPVOID);
    Proc proc = (Proc)version_export("GetFileVersionInfoExW");
    return proc ? proc(flags, filename, handle, length, data) : FALSE;
}

__declspec(dllexport) DWORD WINAPI VerFindFileA(
    DWORD flags,
    LPCSTR filename,
    LPCSTR windows_directory,
    LPCSTR app_directory,
    LPSTR current_directory,
    PUINT current_length,
    LPSTR destination_directory,
    PUINT destination_length)
{
    typedef DWORD (WINAPI *Proc)(
        DWORD, LPCSTR, LPCSTR, LPCSTR, LPSTR, PUINT, LPSTR, PUINT);
    Proc proc = (Proc)version_export("VerFindFileA");
    return proc ? proc(
        flags, filename, windows_directory, app_directory,
        current_directory, current_length,
        destination_directory, destination_length) : 0;
}

__declspec(dllexport) DWORD WINAPI VerFindFileW(
    DWORD flags,
    LPCWSTR filename,
    LPCWSTR windows_directory,
    LPCWSTR app_directory,
    LPWSTR current_directory,
    PUINT current_length,
    LPWSTR destination_directory,
    PUINT destination_length)
{
    typedef DWORD (WINAPI *Proc)(
        DWORD, LPCWSTR, LPCWSTR, LPCWSTR, LPWSTR, PUINT, LPWSTR, PUINT);
    Proc proc = (Proc)version_export("VerFindFileW");
    return proc ? proc(
        flags, filename, windows_directory, app_directory,
        current_directory, current_length,
        destination_directory, destination_length) : 0;
}

__declspec(dllexport) DWORD WINAPI VerInstallFileA(
    DWORD flags,
    LPCSTR source_filename,
    LPCSTR destination_filename,
    LPCSTR source_directory,
    LPCSTR destination_directory,
    LPCSTR current_directory,
    LPSTR temporary_file,
    PUINT temporary_length)
{
    typedef DWORD (WINAPI *Proc)(
        DWORD, LPCSTR, LPCSTR, LPCSTR, LPCSTR, LPCSTR, LPSTR, PUINT);
    Proc proc = (Proc)version_export("VerInstallFileA");
    return proc ? proc(
        flags, source_filename, destination_filename, source_directory,
        destination_directory, current_directory,
        temporary_file, temporary_length) : 0;
}

__declspec(dllexport) DWORD WINAPI VerInstallFileW(
    DWORD flags,
    LPCWSTR source_filename,
    LPCWSTR destination_filename,
    LPCWSTR source_directory,
    LPCWSTR destination_directory,
    LPCWSTR current_directory,
    LPWSTR temporary_file,
    PUINT temporary_length)
{
    typedef DWORD (WINAPI *Proc)(
        DWORD, LPCWSTR, LPCWSTR, LPCWSTR, LPCWSTR, LPCWSTR, LPWSTR, PUINT);
    Proc proc = (Proc)version_export("VerInstallFileW");
    return proc ? proc(
        flags, source_filename, destination_filename, source_directory,
        destination_directory, current_directory,
        temporary_file, temporary_length) : 0;
}

__declspec(dllexport) DWORD WINAPI VerLanguageNameA(
    DWORD language,
    LPSTR buffer,
    DWORD length)
{
    typedef DWORD (WINAPI *Proc)(DWORD, LPSTR, DWORD);
    Proc proc = (Proc)version_export("VerLanguageNameA");
    return proc ? proc(language, buffer, length) : 0;
}

__declspec(dllexport) DWORD WINAPI VerLanguageNameW(
    DWORD language,
    LPWSTR buffer,
    DWORD length)
{
    typedef DWORD (WINAPI *Proc)(DWORD, LPWSTR, DWORD);
    Proc proc = (Proc)version_export("VerLanguageNameW");
    return proc ? proc(language, buffer, length) : 0;
}

BOOL WINAPI DllMain(HINSTANCE instance, DWORD reason, LPVOID reserved)
{
    (void)reserved;
    if (reason == DLL_PROCESS_ATTACH) {
        DisableThreadLibraryCalls(instance);
        if (!patch_main_module_iat()) {
            OutputDebugStringA("MGB_D3D11_HOOK could not patch main module IAT\n");
        }
    }
    return TRUE;
}
