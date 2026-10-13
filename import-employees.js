/**
 * Enterprise Employee Onboarding & Capacity Scaler Utility
 * 
 * Used to expand your employee database as your organization or industry grows.
 * 
 * Examples:
 *   1. Check current capacity & active employees:
 *      node import-employees.js status
 * 
 *   2. Expand total seat capacity (e.g. 25, 50, 200 employees):
 *      node import-employees.js set-capacity 50
 * 
 *   3. Add a single new employee:
 *      node import-employees.js add EMP-101 "Priya Sharma" priya.sharma@vit.edu "Production Line A" "Quality Engineer" "+919876543220"
 * 
 *   4. Bulk import from a JSON file (e.g. employees.json):
 *      node import-employees.js bulk-import sample_employees.json
 */

const fs = require('fs');
const path = require('path');

const DIRECTORY_FILE = path.join(__dirname, 'authorized_directory.json');

function getDirectory() {
    if (!fs.existsSync(DIRECTORY_FILE)) {
        return {
            maxCapacity: 3,
            organization: "VIT Pune Labs",
            database: "attendance-demo-1317e",
            employees: []
        };
    }
    return JSON.parse(fs.readFileSync(DIRECTORY_FILE, 'utf8'));
}

function saveDirectory(data) {
    fs.writeFileSync(DIRECTORY_FILE, JSON.stringify(data, null, 2), 'utf8');
}

const args = process.argv.slice(2);
const command = args[0] ? args[0].toLowerCase() : 'status';

console.log("\n========================================================");
console.log("   ENTERPRISE ATTENDANCE - ACCESS & CAPACITY EXPANDER");
console.log("========================================================\n");

switch (command) {
    case 'status': {
        const data = getDirectory();
        console.log(`Organization:     ${data.organization}`);
        console.log(`Database Project: ${data.database}`);
        console.log(`Current Capacity: ${data.maxCapacity} Seats`);
        console.log(`Enrolled Staff:   ${data.employees.length} / ${data.maxCapacity}\n`);
        console.log("Active Employee Directory:");
        console.log("--------------------------------------------------------------------------------");
        console.log("Seat | ID           | Full Name          | Email                     | Status");
        console.log("--------------------------------------------------------------------------------");
        data.employees.forEach((e, idx) => {
            const seat = String(e.seatNumber || idx + 1).padEnd(4);
            const id = String(e.employeeId).padEnd(12);
            const name = String(e.fullName).padEnd(18).slice(0, 18);
            const email = String(e.email).padEnd(25);
            const status = e.isAuthorized !== false ? "ACTIVE" : "REVOKED";
            console.log(`${seat} | ${id} | ${name} | ${email} | ${status}`);
        });
        console.log("--------------------------------------------------------------------------------\n");
        break;
    }

    case 'set-capacity': {
        const newCap = parseInt(args[1], 10);
        if (!newCap || newCap < 1) {
            console.error("Error: Please provide a valid number (e.g. node import-employees.js set-capacity 50)");
            process.exit(1);
        }
        const data = getDirectory();
        data.maxCapacity = newCap;
        saveDirectory(data);
        console.log(`Success: Capacity expanded to ${newCap} employee seats.`);
        console.log(`Your system can now authenticate up to ${newCap} pre-approved staff members.\n`);
        break;
    }

    case 'add': {
        const id = args[1];
        const name = args[2];
        const email = args[3];
        const dept = args[4] || "Industrial Operations";
        const role = args[5] || "Staff Engineer";
        const phone = args[6] || "+919876543210";

        if (!id || !name || !email) {
            console.log("Usage: node import-employees.js add <ID> <Name> <Email> <Department> <Role> [Phone]");
            console.log("Example: node import-employees.js add EMP-101 \"Priya Sharma\" priya.sharma@vit.edu \"Operations\" \"Engineer\"");
            process.exit(1);
        }

        const data = getDirectory();
        const existingIdx = data.employees.findIndex(e => e.employeeId.toUpperCase() === id.toUpperCase() || e.email.toLowerCase() === email.toLowerCase());

        const newEmployee = {
            employeeId: id.toUpperCase(),
            email: email.toLowerCase(),
            fullName: name,
            department: dept,
            role: role,
            phone: phone,
            isAuthorized: true,
            seatNumber: existingIdx !== -1 ? data.employees[existingIdx].seatNumber : data.employees.length + 1
        };

        if (existingIdx !== -1) {
            data.employees[existingIdx] = newEmployee;
            console.log(`Updated existing employee record: ${name} (${id})`);
        } else {
            if (data.employees.length >= data.maxCapacity) {
                data.maxCapacity = data.employees.length + 1;
                console.log(`Note: Capacity automatically scaled to ${data.maxCapacity} seats.`);
            }
            data.employees.push(newEmployee);
            console.log(`Enrolled new employee: ${name} (${id}) [Seat #${newEmployee.seatNumber}]`);
        }

        saveDirectory(data);
        console.log("Record saved. Don't forget to also add their email & password in the Firebase Authentication Console!\n");
        break;
    }

    case 'bulk-import': {
        const filePath = args[1];
        if (!filePath || !fs.existsSync(filePath)) {
            console.error(`Error: File not found: ${filePath}`);
            console.log("Usage: node import-employees.js bulk-import <path-to-json-file>");
            process.exit(1);
        }

        const newRecords = JSON.parse(fs.readFileSync(filePath, 'utf8'));
        if (!Array.isArray(newRecords)) {
            console.error("Error: JSON file must contain an array of employee objects.");
            process.exit(1);
        }

        const data = getDirectory();
        let addedCount = 0;

        newRecords.forEach((item) => {
            if (!item.email || !item.fullName) return;
            const empId = (item.employeeId || item.id || `EMP-${Date.now()}`).toUpperCase();
            const email = item.email.toLowerCase();

            const existingIdx = data.employees.findIndex(e => e.employeeId === empId || e.email === email);
            const employeeObj = {
                employeeId: empId,
                email: email,
                fullName: item.fullName || item.name,
                department: item.department || "Operations",
                role: item.role || "Employee",
                phone: item.phone || "+919876543210",
                isAuthorized: item.isAuthorized !== false,
                seatNumber: existingIdx !== -1 ? data.employees[existingIdx].seatNumber : data.employees.length + 1
            };

            if (existingIdx !== -1) {
                data.employees[existingIdx] = employeeObj;
            } else {
                data.employees.push(employeeObj);
                addedCount++;
            }
        });

        if (data.employees.length > data.maxCapacity) {
            data.maxCapacity = data.employees.length;
        }

        saveDirectory(data);
        console.log(`Success: Bulk imported ${addedCount} new employees. Total enrolled: ${data.employees.length} (Capacity: ${data.maxCapacity}).\n`);
        break;
    }

    default: {
        console.log("Available commands: status, set-capacity <num>, add <id> <name> <email> <dept> <role> [phone], bulk-import <file.json>");
    }
}
