#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <setupapi.h>
#include <newdev.h>

#include <cstdio>
#include <cwchar>
#include <iterator>

static int Fail(const wchar_t *operation)
{
    fwprintf(stderr, L"%ls failed (0x%08lX)\n", operation, GetLastError());
    return 1;
}

static bool FindDriver(HDEVINFO devices, SP_DEVINFO_DATA *device,
                       const wchar_t *inf, const wchar_t *section, SP_DRVINFO_DATA_W &driver)
{
    SP_DEVINSTALL_PARAMS_W params = {};
    params.cbSize = sizeof(params);
    if (!SetupDiGetDeviceInstallParamsW(devices, device, &params))
        return false;
    params.Flags |= DI_ENUMSINGLEINF | DI_QUIETINSTALL;
    params.FlagsEx &= ~DI_FLAGSEX_FILTERSIMILARDRIVERS;
    params.FlagsEx |= DI_FLAGSEX_ALLOWEXCLUDEDDRVS;
    if (wcslen(inf) >= std::size(params.DriverPath)) {
        SetLastError(ERROR_FILENAME_EXCED_RANGE);
        return false;
    }
    wcscpy_s(params.DriverPath, inf);
    if (!SetupDiSetDeviceInstallParamsW(devices, device, &params))
        return false;

    const DWORD type = section ? SPDIT_CLASSDRIVER : SPDIT_COMPATDRIVER;
    if (!SetupDiBuildDriverInfoList(devices, device, type))
        return false;
    for (DWORD index = 0; SetupDiEnumDriverInfoW(devices, device, type, index, &driver); ++index) {
        if (!section)
            return true;

        // The list of IDs can be longer than the struct, but Windows still fills SectionName.
        SP_DRVINFO_DETAIL_DATA_W detail = {};
        detail.cbSize = sizeof(detail);
        if (!SetupDiGetDriverInfoDetailW(devices, device, &driver, &detail, sizeof(detail), nullptr) &&
            GetLastError() != ERROR_INSUFFICIENT_BUFFER)
            return false;
        // The live PnP property can report the architecture-decorated install section.
        const size_t baseLength = wcslen(detail.SectionName);
        if (_wcsicmp(section, detail.SectionName) == 0 ||
            (wcslen(section) > baseLength && _wcsnicmp(section, detail.SectionName, baseLength) == 0 &&
             _wcsnicmp(section + baseLength, L".NT", 3) == 0))
            return true;
    }
    return false;
}

static int Bind(HDEVINFO devices, const wchar_t *instance, const wchar_t *inf,
                const wchar_t *section, bool install)
{
    SP_DEVINFO_DATA device = {};
    device.cbSize = sizeof(device);
    if (!SetupDiOpenDeviceInfoW(devices, instance, nullptr, 0, &device))
        return Fail(L"Opening the selected device");

    SP_DRVINFO_DATA_W driver = {};
    driver.cbSize = sizeof(driver);
    if (!FindDriver(devices, &device, inf, section, driver)) {
        // AVRCP can switch between the Bluetooth and Media setup classes.
        if (!section || GetLastError() != ERROR_NO_MORE_ITEMS ||
            !FindDriver(devices, nullptr, inf, section, driver))
            return Fail(L"Finding the requested driver in the INF");
    }
    wprintf(L"%ls (%ls)\n", driver.Description, driver.ProviderName);
    if (!install)
        return 0;

    BOOL restart = FALSE;
    if (!DiInstallDevice(nullptr, devices, &device, &driver, 0, &restart))
        return Fail(L"Installing the driver on the selected device");
    return restart ? 3 : 0;
}

int wmain(int argc, wchar_t **argv)
{
    if (argc == 3 && wcscmp(argv[1], L"stage") == 0) {
        wchar_t published[MAX_PATH];
        wchar_t *name = nullptr;
        if (!SetupCopyOEMInfW(argv[2], nullptr, SPOST_PATH, 0, published,
                             static_cast<DWORD>(std::size(published)), nullptr, &name))
            return Fail(L"Staging the driver package");
        wprintf(L"%ls\n", name);
        return 0;
    }
    if (argc < 4 || argc > 5 || (wcscmp(argv[1], L"inspect") != 0 && wcscmp(argv[1], L"bind") != 0)) {
        fputws(L"Usage: ldacbind stage <inf> | inspect/bind <instance> <inf> [install-section]\n", stderr);
        return 2;
    }

    HDEVINFO devices = SetupDiCreateDeviceInfoList(nullptr, nullptr);
    if (devices == INVALID_HANDLE_VALUE)
        return Fail(L"Creating the device information set");
    const int result = Bind(devices, argv[2], argv[3], argc == 5 ? argv[4] : nullptr,
                            wcscmp(argv[1], L"bind") == 0);
    SetupDiDestroyDeviceInfoList(devices);
    return result;
}
